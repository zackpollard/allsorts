import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/reading_facts.dart';
import '../constants.dart';
import '../library/artwork.dart';
import '../library/item_facts.dart';
import '../music/music_facts.dart';
import '../playback/capabilities.dart';
import '../playback/chapters.dart';
import '../playback/device_profile.dart';
import '../playback/pgs_subtitles.dart';
import '../playback/planner.dart';
import '../playback/quality.dart';
import '../playback/quality_forecast.dart';
import '../playback/seek_previews.dart';
import '../playback/size_guess.dart';
import '../playback/stream_facts.dart';
import '../playback/styled/styled_subtitles.dart';
import '../playback/subtitles.dart';
import '../playback/title_copy.dart';
import '../ports.dart';
import 'copy_maker.dart';

/// One of the files that the server has of a title. On its own this device only plays what it knows, so of the others the
/// server makes a copy that it does. It also makes one that is smaller, for someone who wants that.
class TitleFile {
  const TitleFile(
    this.source, {
    required this.canPlay,
    this.copy,
    this.sounds = const [],
    this.refusal,
    this.gaps = const {},
    this.quality = Quality.best,
  });

  final MediaSourceInfo source;

  /// What somebody chose, as [fitQuality] has it for this title.
  final Quality quality;

  /// Whether this device plays it as it is, with the sound it begins with.
  final bool canPlay;

  /// What comes along instead where it does not, or where it is more than somebody wants.
  final TitleCopy? copy;

  /// The tracks of which a copy can have one inside, by their index. Empty for a file that comes as it is, with them all.
  /// Without a [copy] none of them is the one it would have, and someone has to choose.
  final List<int> sounds;

  /// Why there is no copy either. One that [canPlay] comes as it is then, which is not what somebody chose.
  final CopyRefusal? refusal;

  /// Where what comes is not what somebody chose.
  final Set<QualityGap> gaps;

  bool get canCome => canPlay || copy != null;

  /// Whether that is all somebody wants, so that nobody has to ask for a copy.
  bool get isEnough => canPlay && copy == null && quality.isMetBy(source);

  /// How many bytes come, which nobody knows for sure of a copy.
  int get size => copy?.size ?? source.size ?? 0;

  /// What comes, for someone to read before it does. Null for what cannot come.
  QualityForecast? get forecast => switch (copy) {
    final TitleCopy copy => QualityForecast(
      delivery: copy.isPictureKept && copy.promised == null ? Delivery.repackaged : Delivery.converted,
      facts: findFacts(copy.describe(source)),
      size: copy.size,
      gaps: gaps,
    ),
    null when canPlay => QualityForecast(
      delivery: Delivery.original,
      facts: readFacts(source),
      size: source.size,
      gaps: gaps,
    ),
    null => null,
  };

  /// The same file with what the server says to making a copy of it. Without one it comes as it is where this device plays
  /// any of it, as [isPlayed] says: it may have other tracks that can be heard.
  TitleFile withAnswer(CopyAnswer answer, {required bool isPlayed}) {
    final isAsItIs = answer.copy == null && isPlayed;
    final isWanted = isAsItIs && quality.isMetBy(source);
    return TitleFile(
      source,
      canPlay: canPlay || isAsItIs,
      copy: answer.copy,
      sounds: isAsItIs ? const [] : answer.sounds,
      refusal: isWanted ? null : answer.refusal,
      gaps: isWanted ? gaps : answer.gaps,
      quality: quality,
    );
  }
}

/// What there is in [file] as it comes along or is here: what a copy consists of by its pieces, or by what the server has
/// said. Null where nobody knows, as of a picture that was converted before anybody took that down.
StreamFacts? findFacts(MediaSourceInfo file) => switch (TitleCopy.of(file)) {
  null => readFacts(file),
  TitleCopy(:final made?) => made,
  TitleCopy(:final promised?) => promised,
  TitleCopy(isPictureKept: true, :final size) => readFacts(
    file,
  ).withBitrate(findRate(size, (file.runTimeTicks ?? 0).ticks)),
  _ => null,
};

/// What [wanted] means for [item]. A book always comes as it is, and nobody puts together a quality for songs.
Quality fitQuality(BaseItemDto item, Quality wanted) =>
    item.isBook || wanted.isAutomatic || (item.isSong && wanted.custom != null) ? Quality.best : wanted;

/// The files of a title, in the order of the server. [findSound] is for the track that a file begins with, where null is
/// for what the server decides.
List<TitleFile> listFiles(
  BaseItemDto item,
  PlaybackCapabilities capabilities, {
  ConversionChoices choices = const ConversionChoices(),
  int? Function(MediaSourceInfo file)? findSound,
  Quality quality = Quality.best,
}) => item.type == BaseItemKind.book
    // The server tells of the one file of a book only by its path.
    ? [TitleFile(MediaSourceInfo.of(id: item.id), canPlay: true)]
    : [
        for (final source in item.mediaSources)
          TitleFile(
            source,
            canPlay:
                canPlayFile(source, capabilities, choices: choices) &&
                switch (findFirstSound(source, capabilities, choices: choices, wished: findSound?.call(source))) {
                  final MediaStream sound => canPlaySound(sound, capabilities, choices: choices),
                  null => true,
                },
            gaps: findGaps(quality, source),
            quality: quality,
          ),
      ];

/// The first that is enough as it is. Where none is, the first copy that has the picture of its file, or any. Null when
/// nothing can come.
TitleFile? chooseFile(List<TitleFile> files) =>
    files.where((file) => file.isEnough).firstOrNull ??
    files.where((file) => file.copy?.isPictureKept ?? false).firstOrNull ??
    files.where((file) => file.copy != null).firstOrNull ??
    files.where((file) => file.canCome).firstOrNull;

/// How many bytes of [file] come along, as far as that is known before.
int? sizeOfFile(MediaSourceInfo file) => TitleCopy.of(file)?.size ?? file.size;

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

/// [title], which is on this device, with other facts of its file.
BaseItemDto withFile(BaseItemDto title, MediaSourceInfo file) => BaseItemDto({
  ...title.json,
  'MediaSources': [file.json],
});

SeekPreviews? _previewsOf(BaseItemDto item, MediaSourceInfo file) =>
    SeekPreviews.of(item, file, maxWidth: keptPreviewWidth);

FetchLane laneOf(BaseItemDto item) => switch (item.type) {
  BaseItemKind.audio || BaseItemKind.audioBook || BaseItemKind.book => FetchLane.songs,
  _ => FetchLane.videos,
};

/// What the file itself is called in the folder. Whoever takes the same one along finds it there, and so does whoever has
/// the same copy made of the same file.
String nameOfFile(BaseItemDto item, {required String serverId}) {
  final file = item.mediaSources.first;
  if (TitleCopy.of(file) case final TitleCopy copy) {
    final ending = file.videoStream == null ? 'm4a' : 'mp4';
    return _clean('$serverId-${file.id}-${_digest('${copy.recipe} ${file.size}')}.$ending');
  }

  final container = file.container?.split(',').first ?? item.fileExtension;
  return _clean('$serverId-${file.id}.${container.toLowerCase()}');
}

/// The same few letters for the same [text], today and after an update. This is FNV-1a.
String _digest(String text) => utf8
    .encode(text)
    .fold(0xcbf29ce484222325, (hash, byte) => (hash ^ byte) * 0x100000001b3)
    .toUnsigned(48)
    .toRadixString(16);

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
  final previews = _previewsOf(item, file);
  // A picture is asked for by people who are not signed in, too.
  final open = client.withToken(null);
  return {
    ...listPictures(client, item),
    ...listSubtitles(client, item),
    if (file.subtitleStreams.any(isStyled))
      for (final font in StyledSubtitles.listFonts(itemId: id, source: file)) client.resolve(font.path),
    if (previews != null)
      for (var sheet = 0; sheet < previews.sheetCount; sheet++) previews.sheetUri(open, sheet),
    if (file.videoStream != null) client.resolve('/MediaSegments/$sourceId'),
    if (item.hasLyrics ?? false) client.resolve('/Audio/$id/Lyrics'),
    for (final chapter in mapChapters(item)) ?chapter.picture?.uri(client, width: keptCardWidth),
  };
}

/// The subtitles of a title, each by the number of its track.
Set<Uri> listSubtitles(JellyfinClient client, BaseItemDto item) {
  final file = item.mediaSources.first;
  final (id, sourceId) = (item.id!, file.id!);
  final subtitles = file.subtitleStreams;
  return {
    for (final MediaStream(:index!) in subtitles.where((stream) => stream.isTextSubtitleStream ?? false))
      client.resolve(Subtitles.pathOf(itemId: id, sourceId: sourceId, index: index)),
    for (final MediaStream(:index!) in subtitles.where(isStyled))
      client.resolve(StyledSubtitles.pathOf(itemId: id, source: file, index: index)),
    for (final MediaStream(:index!) in subtitles.where(
      (stream) => isPgs(stream) && stream.supportsExternalStream != false,
    ))
      client.resolve(PgsSubtitles.pathOf(itemId: id, sourceId: sourceId, index: index)),
  };
}

/// Those that cards and the page of an item show.
Set<Uri> listPictures(JellyfinClient client, BaseItemDto item) => {
  for (final picture in {item.backdrop, item.wide, item.seriesWide, item.poster, item.logo}.nonNulls)
    picture.uri(client, width: picture.type == ImageType.backdrop ? keptBackdropWidth : keptPictureWidth),
};
