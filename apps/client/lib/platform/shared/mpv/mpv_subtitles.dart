import 'dart:async';

import 'package:core/core.dart';

import 'mpv.dart';

typedef _Reader = StreamController<List<InnerPiece>>;

/// The subtitles in the file that mpv plays. It draws none, and says what it would show at this moment. That is always a
/// line of ASS, whatever the file has. For pictures it has no words, so those cannot be had from it.
class MpvSubtitles {
  MpvSubtitles(this._mpv, {required Future<List<Map<String, Object?>>> Function() findTracks})
    : _findTracks = findTracks;

  /// Two can be on at once. This is what turns each of them on, and where mpv says what it shows. How styled ones look can
  /// be asked for the first alone.
  static const _lines = {'sid': 'sub-text/ass-full', 'secondary-sid': 'secondary-sub-text/ass-full'};
  static const _header = 'sub-ass-extradata';
  static final watched = [..._lines.values];

  /// Everything is off in a new file. mpv would go on with what was on in the last one.
  static final Map<String, String> none = {for (final slot in _lines.keys) slot: 'no'};

  /// By the names that mpv has for them.
  static const _kinds = {
    'subrip': SubtitleKind.text,
    'text': SubtitleKind.text,
    'mov_text': SubtitleKind.text,
    'webvtt': SubtitleKind.text,
    'webvtt-webm': SubtitleKind.text,
    'ass': SubtitleKind.styled,
    'ssa': SubtitleKind.styled,
  };

  final Mpv _mpv;

  /// All of the file, in the order that they have there.
  final Future<List<Map<String, Object?>>> Function() _findTracks;

  final _readers = <String, _Reader>{};

  /// What those that are on are made of, once mpv has turned them on.
  final _on = <_Reader, SubtitleKind>{};

  /// The place of each styled line in the file, which mpv does not say. Two that begin together come in their order.
  final _places = <String, int>{};

  Future<List<InnerTrack>> list() async => [
    for (final track in await _findTracks()) (kind: _kinds[track['codec']], language: track['lang'] as String?),
  ];

  /// See [PlayerSession.readSubtitles].
  Stream<List<InnerPiece>> read(int place) {
    late final _Reader reader;
    reader = _Reader(
      onListen: () => _turnOn(reader, place).catchError(reader.addError),
      onCancel: () => _turnOff(reader),
    );
    return reader.stream;
  }

  Future<void> _turnOn(_Reader reader, int place) async {
    final slot = _lines.keys.firstWhere((slot) => !_readers.containsKey(slot));
    _readers[slot] = reader;
    bool isOn() => _readers[slot] == reader;
    final track = (await _findTracks())[place];
    if (!isOn()) {
      return;
    }

    final id = '${track['id']}';
    await _mpv.set(slot, id);
    final kind = _kinds[track['codec']]!;
    final [chosen, header] = await [slot, if (kind == SubtitleKind.styled) _header else slot].map(_mpv.get).wait;
    if (!isOn()) {
      return;
    }

    // What it has no decoder for it turns off again.
    if (chosen != id) {
      throw const PlayerException('These subtitles cannot be read out of the file');
    }

    if (kind == SubtitleKind.styled) {
      reader.add([InnerHeader(header ?? '')]);
    }
    _on[reader] = kind;
    final line = _lines[slot]!;
    onChange(line, await _mpv.get(line));
  }

  void _turnOff(_Reader reader) {
    _on.remove(reader);
    for (final slot in [..._readers.keys.where((slot) => _readers[slot] == reader)]) {
      _readers.remove(slot);
      _mpv.set(slot, 'no').ignore();
    }
  }

  /// Hears of one of those that are [watched].
  void onChange(String name, String? shown) {
    final reader = _readers[_lines.keys.where((slot) => _lines[slot] == name).firstOrNull];
    final kind = _on[reader];
    if (reader == null || kind == null || shown == null) {
      return;
    }

    final cues = [for (final line in _line.allMatches(shown)) _read(line, kind)];
    if (cues.isNotEmpty) {
      reader.add(cues);
    }
  }

  /// After this nothing more is asked of mpv, which may be busy with the next video.
  void close() {
    _readers.clear();
    _on.clear();
  }

  static final _line = RegExp(
    r'^Dialogue: (\d+),(\d+:\d\d:\d\d\.\d\d),(\d+:\d\d:\d\d\.\d\d),((?:[^,]*,){6})(.*)$',
    multiLine: true,
  );

  /// When the file does not say for how long something stays, mpv ends it after weeks.
  static const _longest = Duration(days: 1);

  InnerCue _read(RegExpMatch line, SubtitleKind kind) {
    final [layer, from, to, fields, words] = line.groups(const [1, 2, 3, 4, 5]).cast<String>();
    final (start, end) = (_readTime(from), _readTime(to));
    return InnerCue(
      start: start,
      end: end - start > _longest ? null : end,
      text: kind == SubtitleKind.styled
          ? '${_places.putIfAbsent(line[0]!, () => _places.length)},$layer,$fields$words'
          : _readWords(words),
    );
  }

  static Duration _readTime(String text) {
    final [hours, minutes, seconds, part] = [...text.split(RegExp('[:.]')).map(int.parse)];
    return Duration(hours: hours, minutes: minutes, seconds: seconds, milliseconds: part * 10);
  }

  static final _color = RegExp(r'\{\\c(?:&H([0-9A-Fa-f]{1,6})&)?\}');

  /// Of words that had no look of their own, only the colours tell something, and those are written as in SRT. What is left
  /// means the same there.
  static String _readWords(String line) => line.replaceAll('<', '&lt;').replaceAllMapped(_color, (match) {
    final color = match[1]?.padLeft(6, '0');
    // ASS has blue first.
    return color == null
        ? '</font>'
        : '</font><font color="#${color.substring(4)}${color.substring(2, 4)}${color.substring(0, 2)}">';
  });
}
