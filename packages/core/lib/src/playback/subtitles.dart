import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';

class SubtitleCue {
  const SubtitleCue({required this.start, required this.end, required this.text});

  final Duration start;
  final Duration end;

  /// As the file has it, with its styling codes.
  final String text;
}

/// The words on screen at one moment.
class SubtitleText {
  const SubtitleText({this.main = '', this.top = '', this.second = ''});

  final String main;

  /// Signs, and speech that would cover something at the bottom.
  final String top;

  /// The same moment in another language.
  final String second;

  bool get isEmpty => main.isEmpty && top.isEmpty && second.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is SubtitleText && other.main == main && other.top == top && other.second == second;

  @override
  int get hashCode => Object.hash(main, top, second);
}

/// Subtitle text from the server, timed by us so it behaves the same everywhere.
class Subtitles {
  Subtitles(List<SubtitleCue> cues) : _cues = [...cues]..sort((a, b) => a.start.compareTo(b.start));

  static Future<Subtitles> load(
    JellyfinClient client, {
    required String itemId,
    required String sourceId,
    required int index,
  }) async {
    final body = await client.send('GET', '/Videos/$itemId/$sourceId/Subtitles/$index/0/Stream.js');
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

  final List<SubtitleCue> _cues;

  /// Overlapping lines are shown together, earliest first.
  ({String main, String top}) at(Duration position) {
    final main = <String>{};
    final top = <String>{};
    for (final cue in _cues.takeWhile((cue) => cue.start <= position)) {
      if (position < cue.end) {
        (_placedAtTop.hasMatch(cue.text) ? top : main).add(plainSubtitleText(cue.text));
      }
    }
    // Effects that place every syllable by itself make no sense as text.
    return (main: _join(main), top: top.length > _mostSigns ? '' : _join(top));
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

  /// Styled files repeat a line for its shadow or glow, hence the sets.
  String _join(Set<String> lines) => lines.where((line) => line.isNotEmpty).join('\n');
}

const _mostSigns = 4;

final _placedAtTop = RegExp(r'\{[^}]*\\(?:an[789]|a[567](?!\d)|pos|move)');

/// Shapes, written as coordinates between `\p1` and `\p0`.
final _drawing = RegExp(r'\{[^}]*\\p[1-9][^}]*\}.*?(?:\{[^}]*\\p0[^}]*\}|$)', dotAll: true);
final _codes = RegExp(r'\{\\[^}]*\}|</?[a-zA-Z][^>]*>');
final _entity = RegExp('&(amp|lt|gt|nbsp|lrm|rlm);');
const _entities = {'amp': '&', 'lt': '<', 'gt': '>', 'nbsp': ' ', 'lrm': '', 'rlm': ''};

/// Drops the styling codes that SRT, VTT and ASS files carry in their text.
String plainSubtitleText(String text) => text
    .replaceAll(_drawing, '')
    .replaceAll(_codes, '')
    .replaceAll(RegExp(r'\\[Nn]|\r\n?'), '\n')
    .replaceAll(r'\h', ' ')
    .replaceAllMapped(_entity, (match) => _entities[match[1]]!)
    .trim();
