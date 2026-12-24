import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../../background.dart';
import '../../constants.dart';
import '../../library/item_facts.dart';
import '../../observable.dart';
import '../../ports.dart';
import '../../remote_file.dart';
import 'font_face.dart';
import 'styled_file.dart';

/// Subtitles in ASS or SSA together with their fonts, which lie in the video beside them.
class StyledSubtitles {
  StyledSubtitles._(this.file, {required this.video});

  final StyledFile file;

  /// Size of the video. Null when the server does not know it.
  final ({int width, int height})? video;

  /// Grows while the fonts come in.
  final fonts = Observable<List<FontFace>>(const []);
  bool _isClosed = false;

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
  /// be had are done without.
  static Future<StyledSubtitles> load(
    JellyfinClient client,
    FileReader files, {
    required String itemId,
    required MediaSourceInfo source,
    required int index,
    required Logger logger,
    Duration fontPatience = styledFontPatience,
  }) async {
    Future<Uint8List> read(Uri uri, {required int limit}) async {
      final part = await files.read(uri, authorization: client.authorization, start: 0, end: limit, wholeLimit: limit);
      return part.total > part.bytes.length ? throw const FileTooLarge() : part.bytes;
    }

    final bytes = await read(
      client.resolve(pathOf(itemId: itemId, source: source, index: index)),
      limit: styledFileBytes,
    );
    final file = await _readFile(bytes, isHd: _isHd(source.videoStream));
    if (file.events.isEmpty) {
      throw const DamagedFile('No styled subtitles');
    }

    final (width, height) = (source.videoStream?.width ?? 0, source.videoStream?.height ?? 0);
    final subtitles = StyledSubtitles._(file, video: width > 0 && height > 0 ? (width: width, height: height) : null);
    final fonts = subtitles._loadFonts(
      [for (final (:name, :path) in listFonts(itemId: itemId, source: source)) (name: name, uri: client.resolve(path))],
      read: (uri) => read(uri, limit: styledFontBytes),
      logger: logger,
    );
    // Letters that change their looks while someone reads them are worse than ones that come late.
    await fonts.timeout(fontPatience, onTimeout: () {});
    return subtitles;
  }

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

  Future<void> _loadFonts(
    List<({String name, Uri uri})> files, {
    required Future<Uint8List> Function(Uri uri) read,
    required Logger logger,
  }) async {
    final wanted = file.families;
    for (final bytes in file.fonts) {
      await _keep(bytes, wanted);
    }
    // Videos bring along dozens of fonts, and only some are for these subtitles. Their names nearly always tell.
    final likely = {
      for (final font in files)
        if (wanted.any((family) => _isAlike(font.name, family))) font,
    };
    for (final font in {...likely, ...files}) {
      final isComplete = wanted.every((family) => fonts.value.any((face) => _isNamed(face, family)));
      if (_isClosed || (isComplete && !likely.contains(font))) {
        break;
      }

      try {
        await _keep(await read(font.uri), wanted);
      } on Exception catch (error) {
        logger.debug('A font is missing: $error');
      }
    }
  }

  Future<void> _keep(Uint8List bytes, Set<String> wanted) async {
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
