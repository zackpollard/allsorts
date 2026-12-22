import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';

/// Part of a line that is sung from one moment to another.
class LyricCue {
  const LyricCue({required this.start, required this.length});

  final Duration start;

  /// How much of the line has been sung once this part is over.
  final int length;
}

class LyricVerse {
  const LyricVerse({required this.text, this.start, this.cues = const []});

  final String text;

  /// Null when the words come without times.
  final Duration? start;

  /// Empty when only whole lines are timed.
  final List<LyricCue> cues;

  /// How many characters have been sung by [position].
  int sungAt(Duration position) {
    if (cues.isEmpty) {
      return text.length;
    }

    return cues.lastWhere((cue) => cue.start <= position, orElse: () => _unsung).length;
  }

  static const _unsung = LyricCue(start: Duration.zero, length: 0);
}

/// The words of a song, and which are being sung.
class Lyrics {
  const Lyrics(this.verses);

  /// Null when there is nothing to read.
  static Lyrics? read(LyricDto lyrics) {
    final verses = [for (final line in lyrics.lyrics) _readVerse(line)];
    return verses.every((verse) => verse.text.isEmpty) ? null : Lyrics(verses);
  }

  final List<LyricVerse> verses;

  /// Timed words follow the song. Others are only there to read.
  bool get isTimed => verses.first.start != null;

  /// The verse being sung, or -1 before the first one.
  int indexAt(Duration position) => verses.lastIndexWhere((verse) => verse.start != null && verse.start! <= position);

  /// When the picture changes after [position]: at the next word or the next line.
  Duration? changeAfter(Duration position) {
    final index = indexAt(position);
    return [if (index >= 0) ...verses[index].cues.map((cue) => cue.start), ?verses.elementAtOrNull(index + 1)?.start]
        .where((moment) => moment > position)
        .fold(null, (first, moment) => first == null || moment < first ? moment : first);
  }

  static LyricVerse _readVerse(LyricLine line) {
    final text = line.text?.trim() ?? '';
    // The server counts from the start of the line as it was, before trimming.
    final trimmed = (line.text?.length ?? 0) - (line.text?.trimLeft().length ?? 0);
    return LyricVerse(
      text: text,
      start: line.start?.ticks,
      cues: [
        for (final cue in line.cues)
          if ((cue.start, cue.endPosition) case (final int start, final int end))
            LyricCue(start: start.ticks, length: (end - trimmed).clamp(0, text.length)),
      ],
    );
  }
}
