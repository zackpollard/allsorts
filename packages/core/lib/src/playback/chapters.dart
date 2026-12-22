import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/artwork.dart';
import '../constants.dart';
import '../library/item_facts.dart';
import 'offers.dart';

/// A named place in a video.
class Chapter {
  const Chapter({required this.name, required this.start, this.picture});

  final String name;
  final Duration start;
  final Artwork? picture;
}

/// The chapters of a video, each with its picture where the server has made one.
List<Chapter> mapChapters(BaseItemDto video) => [
  for (final (index, chapter) in video.chapters.indexed)
    Chapter(
      name: chapter.name ?? '${index + 1}',
      start: (chapter.startPositionTicks ?? 0).ticks,
      picture: chapter.imageTag == null
          ? null
          : Artwork(itemId: video.id!, type: ImageType.chapter, tag: chapter.imageTag!, index: index),
    ),
];

/// What a whole name says in any video. An "Opening" or an "Ending" is a part of the story in a film.
const _names = {
  'opening credits': MediaSegmentType.intro,
  'opening titles': MediaSegmentType.intro,
  'main titles': MediaSegmentType.intro,
  'title sequence': MediaSegmentType.intro,
  'credits': MediaSegmentType.outro,
  'end credits': MediaSegmentType.outro,
  'closing credits': MediaSegmentType.outro,
};
const _episodeNames = {
  'intro': MediaSegmentType.intro,
  'opening': MediaSegmentType.intro,
  'OP': MediaSegmentType.intro,
  'outro': MediaSegmentType.outro,
  'ending': MediaSegmentType.outro,
  'ED': MediaSegmentType.outro,
  'recap': MediaSegmentType.recap,
  'previously': MediaSegmentType.recap,
  'previously on': MediaSegmentType.recap,
  'preview': MediaSegmentType.preview,
  'next time': MediaSegmentType.preview,
  'next episode': MediaSegmentType.preview,
};

/// Numbers and the like, as in `OP 1`.
final _unnamed = RegExp(r'[^\p{L}]+', unicode: true);

/// The intro, the credits and so on, as far as the chapters are named after them. For servers that find none.
List<Segment> findNamedParts(List<Chapter> chapters, {required Duration duration, required bool isEpisode}) => [
  for (final (index, chapter) in chapters.indexed)
    if (_findType(chapter.name, isEpisode: isEpisode) case final type?)
      if (index + 1 < chapters.length ? chapters[index + 1].start : duration case final end
          when _isLikely(type, chapter.start, end, duration))
        Segment(type: type, start: chapter.start, end: end, isGuessed: true),
];

/// Only the credits of a film take long, and then nothing follows them.
bool _isLikely(MediaSegmentType type, Duration start, Duration end, Duration duration) =>
    end > start && (end - start <= longestNamedPart || (type == MediaSegmentType.outro && end == duration));

MediaSegmentType? _findType(String name, {required bool isEpisode}) {
  final words = name.replaceAll(_unnamed, ' ').trim();
  final names = {..._names, if (isEpisode) ..._episodeNames};
  return names[words] ?? names[words.toLowerCase()];
}

extension ChapterSearch on List<Chapter> {
  /// The chapter a position belongs to. Negative before the first.
  int indexAt(Duration position) => lastIndexWhere((chapter) => chapter.start <= position);
}
