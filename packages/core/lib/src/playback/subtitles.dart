import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';

class SubtitleCue {
  const SubtitleCue({required this.start, required this.end, required this.text});

  final Duration start;
  final Duration end;
  final String text;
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
            text: plainSubtitleText(event['Text'] as String? ?? ''),
          ),
    ]);
  }

  final List<SubtitleCue> _cues;

  /// Overlapping lines are shown together, earliest first.
  String at(Duration position) => [
    for (final cue in _cues)
      if (cue.start <= position && position < cue.end && cue.text.isNotEmpty) cue.text,
  ].join('\n');
}

/// Drops the styling codes that SRT, VTT and ASS files carry in their text.
String plainSubtitleText(String text) => text
    .replaceAll(RegExp(r'\{\\[^}]*\}'), '')
    .replaceAll(RegExp(r'</?[a-zA-Z][^>]*>'), '')
    .replaceAll(RegExp(r'\\[Nn]|\r\n?'), '\n')
    .replaceAll(r'\h', ' ')
    .trim();
