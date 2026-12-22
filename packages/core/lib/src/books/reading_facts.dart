import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';

/// How far someone is in a book. The server keeps it where it keeps the position in a film,
/// so these numbers have to mean the same as in the official app.
extension ReadingFacts on BaseItemDto {
  /// From 0 to 1, or null when the book was not started or there is no telling.
  double? get readingProgress {
    final position = userData?.playbackPositionTicks ?? 0;
    final total = runTimeTicks ?? 0;
    // Older servers give every book the length of a text, whatever it is.
    final isKnown = total > 0 && (total != textBookTicks || !isDrawn);
    return position == 0 || !isKnown ? null : (position / total).clamp(0, 1);
  }

  /// A book, whether someone reads it or has it read to them.
  bool get isBook => type == BaseItemKind.book || type == BaseItemKind.audioBook;

  /// What it is one of several of: the series of a comic, or the audiobook a file belongs to.
  /// Null when it stands alone.
  String? get wholeName {
    final whole = switch (type) {
      BaseItemKind.book => seriesName,
      BaseItemKind.audioBook => album,
      _ => null,
    };
    return whole == null || whole.isEmpty || whole == name ? null : whole;
  }

  /// A book of pictures, whose position is a page and not a share of the whole.
  bool get isDrawn => const {'cbz', 'cbr', 'cb7', 'cbt', 'pdf'}.contains(fileExtension);

  /// In small letters, or empty when the server does not say where the file is.
  String get fileExtension => (path ?? '').split('/').last.split('.').last.toLowerCase();

  /// Whether there is a place to carry on from.
  bool get isStarted => (userData?.playbackPositionTicks ?? 0) > 0;

  /// The page a comic was left at, counted from 0.
  int get page => (userData?.playbackPositionTicks ?? 0) ~/ ticksPerPage;

  /// The share of a text that was read, from 0 to 1.
  double get textProgress => ((userData?.playbackPositionTicks ?? 0) / textBookTicks).clamp(0, 1);

  List<String> get authors => [
    for (final person in people)
      if (person.type == PersonKind.author || person.type == PersonKind.writer) ?person.name,
  ];
}

int pageTicks(int page) => page * ticksPerPage;

/// Rounded up, so that a place is never read back as the end of the page before it.
int textTicks(double progress) => (progress * textBookTicks).ceil();
