import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/markup.dart';
import '../library/item_facts.dart';

class SubtitleCue {
  const SubtitleCue({required this.start, required this.end, required this.text});

  final Duration start;
  final Duration end;

  /// As the file has it, with its styling codes.
  final String text;

  bool get isAtTop => _placedAtTop.hasMatch(text);
}

/// What sets one voice apart from another. The colour is `0xRRGGBB`, or null when the file has none.
typedef SubtitleStyle = ({bool isItalic, bool isBold, int? color});

/// A piece of a line that looks the same throughout.
typedef SubtitleRun = ({String text, SubtitleStyle style});

/// One or more lines of subtitles.
class SubtitleWords {
  const SubtitleWords(this.runs);

  /// Reads the styling codes that SRT, VTT and ASS files carry in their text. Colours come only from SRT and VTT,
  /// where they tell who speaks. In ASS they belong to a design that is not drawn here.
  factory SubtitleWords.read(String text) {
    final runs = <SubtitleRun>[];
    final colors = <int?>[];
    var isItalic = false;
    var isBold = false;
    void add(String words) {
      if (words.isNotEmpty) {
        final style = (isItalic: isItalic, isBold: isBold, color: colors.lastOrNull);
        runs.add((text: _readCharacters(words), style: style));
      }
    }

    void obey(String code) {
      switch (code.toLowerCase()) {
        case '<i>' || '</i>':
          isItalic = code[1] != '/';
        case '<b>' || '</b>':
          isBold = code[1] != '/';
        case '</font>' when colors.isNotEmpty:
          colors.removeLast();
        case final font when font.startsWith('<font'):
          final color = _color.firstMatch(font)?[1];
          colors.add(color == null ? colors.lastOrNull : int.parse(color, radix: 16));
        case _ when code.startsWith('{'):
          for (final style in _style.allMatches(code)) {
            final isOn = style[2] != '0';
            switch (style[1]) {
              case 'i':
                isItalic = isOn;
              case 'b':
                isBold = isOn;
              case _:
                isItalic = false;
                isBold = false;
            }
          }
      }
    }

    final written = text.replaceAll(_drawing, '');
    var at = 0;
    for (final code in _codes.allMatches(written)) {
      add(written.substring(at, code.start));
      obey(code[0]!);
      at = code.end;
    }
    add(written.substring(at));
    return SubtitleWords(_trim(runs));
  }

  static const empty = SubtitleWords([]);

  final List<SubtitleRun> runs;

  String get text => runs.map((run) => run.text).join();

  bool get isEmpty => runs.isEmpty;

  bool get isNotEmpty => runs.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is SubtitleWords &&
      other.runs.length == runs.length &&
      runs.indexed.every((entry) => other.runs[entry.$1] == entry.$2);

  @override
  int get hashCode => Object.hashAll(runs);

  @override
  String toString() => text;

  /// Each of the [blocks] on lines of its own.
  static SubtitleWords join(Iterable<SubtitleWords> blocks) {
    final runs = <SubtitleRun>[];
    for (final block in blocks.where((block) => block.isNotEmpty)) {
      final first = block.runs.first;
      runs.addAll([if (runs.isEmpty) first else (text: '\n${first.text}', style: first.style), ...block.runs.skip(1)]);
    }
    return SubtitleWords(runs);
  }
}

/// What is on screen at one moment.
class SubtitleText {
  const SubtitleText({
    this.main = SubtitleWords.empty,
    this.top = SubtitleWords.empty,
    this.second = SubtitleWords.empty,
  });

  final SubtitleWords main;

  /// Signs, and speech that would cover something at the bottom.
  final SubtitleWords top;

  /// The same moment in another language.
  final SubtitleWords second;

  bool get isEmpty => main.isEmpty && top.isEmpty && second.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is SubtitleText && other.main == main && other.top == top && other.second == second;

  @override
  int get hashCode => Object.hash(main, top, second);
}

/// Subtitle text from the server, timed by us so it behaves the same everywhere.
class Subtitles {
  Subtitles(List<SubtitleCue> cues) : _cues = _arrange(cues);

  /// Where the server has them.
  static String pathOf({required String itemId, required String sourceId, required int index}) =>
      '/Videos/$itemId/$sourceId/Subtitles/$index/0/Stream.js';

  static Future<Subtitles> load(
    JellyfinClient client, {
    required String itemId,
    required String sourceId,
    required int index,
  }) async {
    final body = await client.send('GET', pathOf(itemId: itemId, sourceId: sourceId, index: index));
    final events = body is Map<String, Object?> ? body['TrackEvents'] : null;
    return Subtitles([
      if (events is List)
        for (final event in events.whereType<Map<String, Object?>>())
          SubtitleCue(
            start: ((event['StartPositionTicks'] as num?)?.toInt() ?? 0).ticks,
            end: ((event['EndPositionTicks'] as num?)?.toInt() ?? 0).ticks,
            text: event['Text'] as String? ?? '',
          ),
    ]);
  }

  List<SubtitleCue> _cues;

  /// Those that came with [add]. The same line can come again, and says better then when it ends.
  final _added = <(Duration, String), SubtitleCue>{};

  /// For subtitles that begin with none and come a few at a time.
  void add(Iterable<SubtitleCue> cues) {
    for (final cue in cues) {
      _added[(cue.start, cue.text)] = cue;
    }
    _cues = _arrange(_added.values);
  }

  static List<SubtitleCue> _arrange(Iterable<SubtitleCue> cues) =>
      _cutTails([...cues]..sort((a, b) => a.start.compareTo(b.start)));

  /// A line that is still there for a moment when the next one comes would jump up and be gone. People who talk at the
  /// same time overlap for longer.
  static List<SubtitleCue> _cutTails(List<SubtitleCue> cues) => [
    for (final (index, cue) in cues.indexed)
      SubtitleCue(
        start: cue.start,
        end:
            cues
                .skip(index + 1)
                .takeWhile((next) => next.start < cue.end)
                .where((next) => _isTail(cue, next))
                .firstOrNull
                ?.start ??
            cue.end,
        text: cue.text,
      ),
  ];

  static bool _isTail(SubtitleCue cue, SubtitleCue next) {
    final tail = cue.end - next.start;
    return tail < _longestTail && tail < next.start - cue.start && next.end > cue.end && next.isAtTop == cue.isAtTop;
  }

  /// Overlapping lines are shown together, earliest first.
  ({SubtitleWords main, SubtitleWords top}) at(Duration position) {
    // Styled files repeat a line for its shadow or glow, so every text is taken once.
    final main = <String, SubtitleWords>{};
    final top = <String, SubtitleWords>{};
    for (final cue in _cues.takeWhile((cue) => cue.start <= position)) {
      if (position < cue.end) {
        final words = SubtitleWords.read(cue.text);
        (cue.isAtTop ? top : main).putIfAbsent(words.text, () => words);
      }
    }
    return (
      main: SubtitleWords.join(main.values),
      // Effects that place every syllable by itself make no sense as text.
      top: top.length > _mostSigns ? SubtitleWords.empty : SubtitleWords.join(top.values),
    );
  }

  /// When something else has to be shown next. Null when nothing follows.
  Duration? changeAfter(Duration position) {
    Duration? next;
    for (final cue in _cues) {
      if (cue.start > position) {
        return next == null || cue.start < next ? cue.start : next;
      }

      if (cue.end > position && (next == null || cue.end < next)) {
        next = cue.end;
      }
    }
    return next;
  }
}

const _mostSigns = 4;
const _longestTail = Duration(seconds: 1);

final _placedAtTop = RegExp(r'\{[^}]*\\(?:an[789]|a[567](?!\d)|pos|move)');

/// Shapes, written as coordinates between `\p1` and `\p0`.
final _drawing = RegExp(r'\{[^}]*\\p[1-9][^}]*\}.*?(?:\{[^}]*\\p0[^}]*\}|$)', dotAll: true);
final _codes = RegExp(r'\{\\[^}]*\}|</?[a-zA-Z][^>]*>');

/// Italic and bold in ASS, which `\r` takes back.
final _style = RegExp(r'\\(?:([ib])(\d+)|r)');
final _color = RegExp('color=["\']?#([0-9a-f]{6})\\b');

String _readCharacters(String text) =>
    decodeEntities(text.replaceAll(RegExp(r'\\[Nn]|\r\n?'), '\n').replaceAll(r'\h', ' ')).replaceAll('\u00a0', ' ');

/// Files put spaces and empty lines around their words.
List<SubtitleRun> _trim(List<SubtitleRun> runs) {
  final first = runs.indexWhere((run) => run.text.trim().isNotEmpty);
  if (first < 0) {
    return const [];
  }

  final last = runs.lastIndexWhere((run) => run.text.trim().isNotEmpty);
  final kept = runs.sublist(first, last + 1);
  kept.first = (text: kept.first.text.trimLeft(), style: kept.first.style);
  kept.last = (text: kept.last.text.trimRight(), style: kept.last.style);
  return kept;
}
