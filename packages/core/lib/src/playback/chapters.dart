import '../library/artwork.dart';

/// A named place in a video.
class Chapter {
  const Chapter({required this.name, required this.start, this.picture});

  final String name;
  final Duration start;
  final Artwork? picture;
}

extension ChapterSearch on List<Chapter> {
  /// The chapter a position belongs to. Negative before the first.
  int indexAt(Duration position) => lastIndexWhere((chapter) => chapter.start <= position);
}
