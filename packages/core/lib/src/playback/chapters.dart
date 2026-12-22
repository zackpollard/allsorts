import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/artwork.dart';
import '../library/item_facts.dart';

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

extension ChapterSearch on List<Chapter> {
  /// The chapter a position belongs to. Negative before the first.
  int indexAt(Duration position) => lastIndexWhere((chapter) => chapter.start <= position);
}
