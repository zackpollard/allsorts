import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../../background.dart';
import '../../constants.dart';
import '../../library/item_facts.dart';
import '../../observable.dart';
import '../../ports.dart';
import '../../remote_file.dart';
import '../inner_subtitles.dart';
import 'font_face.dart';
import 'styled_file.dart';

/// Subtitles in ASS or SSA together with their fonts, which lie in the video beside them.
class StyledSubtitles {
  StyledSubtitles._(
    this.file, {
    required this.video,
    required List<({String name, Uri uri})> fontFiles,
    required Future<Uint8List> Function(Uri uri, {required int limit}) read,
    required Logger logger,
  }) : _fontFiles = fontFiles,
       _read = read,
       _logger = logger;

  final StyledFile file;
  final List<({String name, Uri uri})> _fontFiles;
  final Future<Uint8List> Function(Uri uri, {required int limit}) _read;
  final Logger _logger;

  /// Size of the video. Null when the server does not know it.
  final ({int width, int height})? video;

  /// Grows while the fonts come in.
  final fonts = Observable<List<FontFace>>(const []);

  /// Changes when lines have come in. The [file] is the same as before.
  final arrivals = Observable(0);
  bool _isClosed = false;

  /// Every font that was fetched, by where it is. Lines that come later may ask for it.
  final _seen = <Uri, List<FontFace>>{};
  Future<void> _loading = Future.value();

  /// Where the server has them.
  static String pathOf({required String itemId, required MediaSourceInfo source, required int index}) {
    final stream = source.mediaStreams.where((stream) => stream.index == index).firstOrNull;
    // Asked for the newer kind, 10.11 hands out only the words of an old file.
    final kind = stream?.path?.toLowerCase().endsWith('.ssa') ?? false ? 'ssa' : 'ass';
    return '/Videos/$itemId/${source.id}/Subtitles/$index/0/Stream.$kind';
  }

  /// The fonts in a video, and where the server has them.
  static List<({String name, String path})> listFonts({required String itemId, required MediaSourceInfo source}) => [
    for (final attachment in source.mediaAttachments)
      if (_isFont(attachment))
        (
          name: attachment.fileName ?? '',
          path: attachment.deliveryUrl ?? '/Videos/$itemId/${source.id}/Attachments/${attachment.index}',
        ),
  ];

  /// Throws [DamagedFile] when there is nothing in it, and [ApiException] when it cannot be fetched. Fonts that cannot
  /// be had are done without, and those of [shown], which are on screen until these are there, are not fetched again.
  static Future<StyledSubtitles> load(
    JellyfinClient client,
    FileReader files, {
    required String itemId,
    required MediaSourceInfo source,
    required int index,
    required Logger logger,
    StyledSubtitles? shown,
    Duration fontPatience = styledFontPatience,
  }) async {
    final read = _readWith(client, files);
    final bytes = await read(
      client.resolve(pathOf(itemId: itemId, source: source, index: index)),
      limit: styledFileBytes,
    );
    final file = await _readFile(bytes, isHd: _isHd(source.videoStream));
    if (file.events.isEmpty) {
      throw const DamagedFile('No styled subtitles');
    }

    final subtitles = _of(client, read, itemId: itemId, source: source, file: file, logger: logger);
    if (shown != null) {
      subtitles._loading = shown._loading.then((_) {
        subtitles._seen.addAll(shown._seen);
        subtitles.fonts.value = shown.fonts.value;
      });
    }
    await subtitles._awaitFonts(fontPatience);
    return subtitles;
  }

  /// The same for those that come out of the video while it plays. This has the [header] and no lines yet, which come
  /// with [add]. The fonts still come from the server, which has them at hand.
  static StyledSubtitles begin(
    JellyfinClient client,
    FileReader files, {
    required String itemId,
    required MediaSourceInfo source,
    required String header,
    required Logger logger,
  }) => _of(
    client,
    _readWith(client, files),
    itemId: itemId,
    source: source,
    file: StyledFile.read(utf8.encode(header), isHd: _isHd(source.videoStream)),
    logger: logger,
  );

  static StyledSubtitles _of(
    JellyfinClient client,
    Future<Uint8List> Function(Uri uri, {required int limit}) read, {
    required String itemId,
    required MediaSourceInfo source,
    required StyledFile file,
    required Logger logger,
  }) {
    final (width, height) = (source.videoStream?.width ?? 0, source.videoStream?.height ?? 0);
    return StyledSubtitles._(
      file,
      video: width > 0 && height > 0 ? (width: width, height: height) : null,
      fontFiles: [
        for (final (:name, :path) in listFonts(itemId: itemId, source: source)) (name: name, uri: client.resolve(path)),
      ],
      read: read,
      logger: logger,
    );
  }

  static Future<Uint8List> Function(Uri uri, {required int limit}) _readWith(JellyfinClient client, FileReader files) =>
      (uri, {required limit}) async {
        final part = await files.read(
          uri,
          authorization: client.authorization,
          start: 0,
          end: limit,
          wholeLimit: limit,
        );
        return part.total > part.bytes.length ? throw const FileTooLarge() : part.bytes;
      };

  /// Takes in lines, and completes once the fonts that they ask for are there or nobody should wait for them any longer.
  Future<void> add(List<InnerPiece> pieces, {Duration fontPatience = styledFontPatience}) async {
    final known = file.families.length;
    file.add(pieces);
    if (file.families.length > known) {
      await _awaitFonts(fontPatience);
    }
    arrivals.value++;
  }

  /// Letters that change their looks while someone reads them are worse than ones that come late.
  Future<void> _awaitFonts(Duration patience) =>
      (_loading = _loading.then((_) => _loadFonts())).timeout(patience, onTimeout: () {});

  /// By itself, as [client] and [files] cannot be handed to where it is read.
  static Future<StyledFile> _readFile(Uint8List bytes, {required bool isHd}) =>
      runHeavy(bytes.length, () => StyledFile.read(bytes, isHd: isHd));

  /// Players go by the size when a video does not say which colours it has.
  static bool _isHd(MediaStream? video) =>
      (video?.colorSpace ?? ((video?.width ?? 0) >= 1280 || (video?.height ?? 0) > 576 ? _hdColors : '')) == _hdColors;

  static const _hdColors = 'bt709';

  static bool _isFont(MediaAttachment attachment) {
    final kind = '${attachment.mimeType} ${attachment.codec} ${attachment.fileName}'.toLowerCase();
    return const ['font', 'ttf', 'otf', 'ttc', 'truetype', 'opentype'].any(kind.contains);
  }

  /// Nothing more is fetched after this.
  void close() => _isClosed = true;

  Future<void> _loadFonts() async {
    final wanted = {...file.families};
    bool isMissing(String family) => !fonts.value.any((face) => _isNamed(face, family));
    for (final bytes in file.fonts) {
      await _keep(bytes, wanted);
    }
    // Videos bring along dozens of fonts, and only some are for these subtitles. Their names nearly always tell.
    final likely = {
      for (final font in _fontFiles)
        if (wanted.any((family) => _isAlike(font.name, family))) font,
    };
    for (final font in {...likely, ..._fontFiles}) {
      if (_isClosed || (!wanted.any(isMissing) && !likely.contains(font))) {
        break;
      }

      if (_seen[font.uri] case final faces?
          when !faces.any((face) => wanted.where(isMissing).any((family) => _isNamed(face, family)))) {
        continue;
      }

      try {
        _seen[font.uri] = await _keep(await _read(font.uri, limit: styledFontBytes), wanted);
      } on Exception catch (error) {
        _seen[font.uri] = const [];
        _logger.debug('A font is missing: $error');
      }
    }
  }

  Future<List<FontFace>> _keep(Uint8List bytes, Set<String> wanted) async {
    final faces = await runHeavy(bytes.length, () => FontFace.readAll(bytes));
    final kept = [...fonts.value];
    var size = kept.fold(0, (sum, face) => sum + face.size);
    for (final face in faces.where((face) => wanted.any((family) => _isNamed(face, family)))) {
      if (size + face.size <= styledFontBytes && !kept.any((known) => known.id == face.id)) {
        kept.add(face);
        size += face.size;
      }
    }
    fonts.value = kept;
    for (final face in faces.where((face) => !kept.contains(face))) {
      face.dropBytes();
    }
    return faces;
  }

  static bool _isNamed(FontFace face, String family) => face.families.contains(family) || face.isCalled(family);

  static final _filling = RegExp('[^a-z0-9]');
  static const _telling = 4;

  /// Times New Roman comes as `timesbd.ttf`.
  static bool _isAlike(String fileName, String family) {
    final (a, b) = (fileName.toLowerCase().replaceAll(_filling, ''), family.replaceAll(_filling, ''));
    final length = min(_telling, b.length);
    return length > 0 && a.length >= length && a.startsWith(b.substring(0, length));
  }
}
