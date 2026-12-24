import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/reading_facts.dart';
import '../constants.dart';
import '../library/artwork.dart';
import '../library/item_facts.dart';
import '../playback/capabilities.dart';
import '../playback/chapters.dart';
import '../playback/device_profile.dart';
import '../playback/pgs_subtitles.dart';
import '../playback/seek_previews.dart';
import '../playback/styled/styled_subtitles.dart';
import '../playback/subtitles.dart';
import '../ports.dart';

/// One of the files that the server has of a title. Only whole ones are taken along, so this device has to play it
/// without help.
typedef TitleFile = ({MediaSourceInfo source, bool canPlay});

/// The files of a title, in the order of the server.
List<TitleFile> listFiles(
  BaseItemDto item,
  PlaybackCapabilities capabilities, {
  ConversionChoices choices = const ConversionChoices(),
}) => item.type == BaseItemKind.book
    // The server tells of the one file of a book only by its path.
    ? [(source: MediaSourceInfo.of(id: item.id), canPlay: true)]
    : [
        for (final source in item.mediaSources)
          (source: source, canPlay: canPlayFile(source, capabilities, choices: choices)),
      ];

/// The first that plays here, or null when none does.
TitleFile? chooseFile(List<TitleFile> files) => files.where((file) => file.canPlay).firstOrNull;

/// [item] as it is on this device: with the one file that comes along, and only those seek pictures that do.
///
/// What belongs to a file other than the first the server keeps with an item of its own, which is [version] then. The
/// pictures of its chapters cannot be asked for by way of this one.
BaseItemDto keepFile(BaseItemDto item, MediaSourceInfo file, {BaseItemDto? version}) {
  final previews = _previewsOf(version ?? item, file);
  final sizes = (version ?? item).trickplay?[file.id];
  return BaseItemDto(
    {
      ...item.json,
      'MediaSources': [file.json],
      'MediaSourceCount': 1,
      if (version != null)
        'Chapters': [
          for (final chapter in version.chapters) {...chapter.json}..remove('ImageTag'),
        ],
      'Trickplay': previews == null || sizes is! Map<String, Object?>
          ? null
          : {
              file.id!: {'${previews.width}': sizes['${previews.width}']},
            },
    }..removeWhere((_, value) => value == null),
  );
}

SeekPreviews? _previewsOf(BaseItemDto item, MediaSourceInfo file) =>
    SeekPreviews.of(item, file, maxWidth: keptPreviewWidth);

FetchLane laneOf(BaseItemDto item) => switch (item.type) {
  BaseItemKind.audio || BaseItemKind.audioBook || BaseItemKind.book => FetchLane.songs,
  _ => FetchLane.videos,
};

/// What the file itself is called in the folder. Whoever takes the same one along finds it there.
String nameOfFile(BaseItemDto item, {required String serverId}) {
  final file = item.mediaSources.first;
  final container = file.container?.split(',').first ?? item.fileExtension;
  return _clean('$serverId-${file.id}.${container.toLowerCase()}');
}

/// What a copy of [uri] is called in the folder: a picture, or subtitles. There is one of each, whatever size or kind
/// was asked for. Null for what no copies are made of.
String? nameOfCopy(Uri uri, {required String serverId}) {
  // The server may be below a path of its own, and at another address by now.
  final path = _copied.firstMatch(uri.path)?[0];
  return path == null ? null : _clean('$serverId$path');
}

/// The title whose file [uri] leads to, when that is a book.
String? findBook(Uri uri) => _bookFile.firstMatch(uri.path)?[1];

final _copied = RegExp('/(?:Items/[^/]+/Images|Videos|Audio|MediaSegments)/.+');
final _bookFile = RegExp(r'/Items/([^/]+)/File$');
final _unclean = RegExp('[^A-Za-z0-9._-]');

String _clean(String name) => name.replaceAll('/', '-').replaceAll(_unclean, '_');

/// All that belongs to a title apart from its file: what is drawn over it, what it is shown with, and where its parts
/// are. [item] is as [keepFile] made it.
Set<Uri> listExtras(JellyfinClient client, BaseItemDto item) {
  final file = item.mediaSources.first;
  final (id, sourceId) = (item.id!, file.id!);
  final subtitles = file.subtitleStreams;
  final previews = _previewsOf(item, file);
  // A picture is asked for by people who are not signed in, too.
  final open = client.withToken(null);
  return {
    ...listPictures(client, item),
    for (final MediaStream(:index!) in subtitles.where((stream) => stream.isTextSubtitleStream ?? false))
      client.resolve(Subtitles.pathOf(itemId: id, sourceId: sourceId, index: index)),
    for (final MediaStream(:index!) in subtitles.where(isStyled))
      client.resolve(StyledSubtitles.pathOf(itemId: id, source: file, index: index)),
    for (final MediaStream(:index!) in subtitles.where(
      (stream) => isPgs(stream) && stream.supportsExternalStream != false,
    ))
      client.resolve(PgsSubtitles.pathOf(itemId: id, sourceId: sourceId, index: index)),
    if (subtitles.any(isStyled))
      for (final font in StyledSubtitles.listFonts(itemId: id, source: file)) client.resolve(font.path),
    if (previews != null)
      for (var sheet = 0; sheet < previews.sheetCount; sheet++) previews.sheetUri(open, sheet),
    if (file.videoStream != null) client.resolve('/MediaSegments/$sourceId'),
    if (item.hasLyrics ?? false) client.resolve('/Audio/$id/Lyrics'),
    for (final chapter in mapChapters(item)) ?chapter.picture?.uri(client, width: keptCardWidth),
  };
}

/// Those that cards and the page of an item show.
Set<Uri> listPictures(JellyfinClient client, BaseItemDto item) => {
  for (final picture in {item.backdrop, item.wide, item.seriesWide, item.poster, item.logo}.nonNulls)
    picture.uri(client, width: picture.type == ImageType.backdrop ? keptBackdropWidth : keptPictureWidth),
};
