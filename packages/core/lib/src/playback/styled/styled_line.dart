import 'dart:math';

import 'styled_file.dart';

/// How letters look at one moment. Lengths count in dots of the canvas of the file.
class StyledPen {
  StyledPen.of(StyledStyle style) {
    reset(style);
  }

  StyledPen._();

  /// What codes without a value go back to.
  late StyledStyle style;
  late String family;

  /// From 100 for thin to 900 for heavy.
  late int weight;
  late bool isItalic;
  late bool isUnderlined;
  late bool isStruckOut;
  late double size;
  late double scaleX;
  late double scaleY;
  late double spacing;

  /// See [StyledStyle.colors] and [StyledStyle.clearness].
  late List<int> colors;
  late List<int> clearness;
  late StyledEdge edge;
  late double edgeX;
  late double edgeY;
  late double shadowX;
  late double shadowY;

  /// How far a glow reaches.
  late double blur;

  /// How often the edge is softened by a dot of the video.
  late int softness;

  /// Turned around each axis, in degrees.
  late double angleX;
  late double angleY;
  late double angleZ;

  /// How far letters lean over, as a part of their height, and climb, as a part of their width.
  late double leanX;
  late double leanY;
  late bool isDirectionFree;

  static const boldWeight = 700;
  static const plainWeight = 400;

  void reset(StyledStyle style) {
    this.style = style;
    family = style.family;
    weight = style.isBold ? boldWeight : plainWeight;
    isItalic = style.isItalic;
    isUnderlined = style.isUnderlined;
    isStruckOut = style.isStruckOut;
    size = style.size;
    scaleX = style.scaleX;
    scaleY = style.scaleY;
    spacing = style.spacing;
    colors = [...style.colors];
    clearness = [...style.clearness];
    edge = style.edge;
    edgeX = edgeY = style.outline;
    shadowX = shadowY = style.shadow;
    blur = 0;
    softness = 0;
    angleX = angleY = 0;
    angleZ = style.angle;
    leanX = leanY = 0;
    isDirectionFree = style.isDirectionFree;
  }

  StyledPen copy() => StyledPen._()
    ..style = style
    ..family = family
    ..weight = weight
    ..isItalic = isItalic
    ..isUnderlined = isUnderlined
    ..isStruckOut = isStruckOut
    ..size = size
    ..scaleX = scaleX
    ..scaleY = scaleY
    ..spacing = spacing
    ..colors = [...colors]
    ..clearness = [...clearness]
    ..edge = edge
    ..edgeX = edgeX
    ..edgeY = edgeY
    ..shadowX = shadowX
    ..shadowY = shadowY
    ..blur = blur
    ..softness = softness
    ..angleX = angleX
    ..angleY = angleY
    ..angleZ = angleZ
    ..leanX = leanX
    ..leanY = leanY
    ..isDirectionFree = isDirectionFree;

  bool looksLike(StyledPen other) =>
      family == other.family &&
      weight == other.weight &&
      isItalic == other.isItalic &&
      isUnderlined == other.isUnderlined &&
      isStruckOut == other.isStruckOut &&
      size == other.size &&
      scaleX == other.scaleX &&
      scaleY == other.scaleY &&
      spacing == other.spacing &&
      _isSame(colors, other.colors) &&
      _isSame(clearness, other.clearness) &&
      edge == other.edge &&
      edgeX == other.edgeX &&
      edgeY == other.edgeY &&
      shadowX == other.shadowX &&
      shadowY == other.shadowY &&
      blur == other.blur &&
      softness == other.softness &&
      angleX == other.angleX &&
      angleY == other.angleY &&
      angleZ == other.angleZ &&
      leanX == other.leanX &&
      leanY == other.leanY;

  static bool _isSame(List<int> a, List<int> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  bool get isTurned => angleX != 0 || angleY != 0 || angleZ != 0 || leanX != 0 || leanY != 0;
}

/// How letters change when their turn in a song comes.
enum Karaoke {
  /// At once.
  switched,

  /// From one side to the other.
  swept,

  /// At once, and the edge only appears then.
  edged,
}

/// A piece of a line that looks the same throughout.
class StyledRun {
  StyledRun({required this.pen, required this.text, this.shape, this.sung = 1, this.karaoke});

  final StyledPen pen;

  /// Ends of lines are `\n`. Empty for a shape.
  String text;
  final StyledShapeCode? shape;
  final Karaoke? karaoke;

  /// How much of it has been sung, from 0 to 1.
  final double sung;
}

/// A shape drawn with lines and curves, as the file has it.
typedef StyledShapeCode = ({String commands, double scale, double lift});

typedef StyledPlace = ({double x, double y});
typedef StyledBox = ({double left, double top, double right, double bottom});

/// What moves a line across the screen without any codes.
typedef StyledScroll = ({StyledScrolling direction, double shift, double top, double bottom});

enum StyledScrolling { left, right, up, down }

/// A line at one moment.
class StyledLook {
  StyledLook._(this.pen, {required this.alignment, required this.wrapping});

  final runs = <StyledRun>[];

  /// What comes next is written like this.
  final StyledPen pen;

  /// See [StyledStyle.alignment].
  int alignment;
  Wrapping wrapping;

  /// Where the file puts it. Null for the usual place.
  StyledPlace? place;

  /// What it turns around. Null for its own place.
  StyledPlace? origin;

  /// Only what is within can be seen, or only what is outside.
  StyledBox? window;
  bool isWindowInverted = false;
  StyledShapeCode? stencil;
  bool isStencilInverted = false;

  /// From 0 for fully there to 255 for gone.
  int fade = 0;
  StyledScroll? scroll;

  bool _hasAlignment = false;
  bool _hasFade = false;
}

/// From when to when something changes, in milliseconds after the line has come. Both are the same for what changes
/// at once.
typedef _Span = ({int from, int to});

typedef _Change = void Function(_Moment moment, double power);

class _Moment {
  _Moment(this.at, this.look);

  final int at;
  final StyledLook look;

  StyledPen get pen => look.pen;
}

sealed class _Part {
  const _Part();
}

class _Words extends _Part {
  const _Words(this.text);

  final String text;
}

class _Drawing extends _Part {
  const _Drawing(this.shape);

  final StyledShapeCode shape;
}

class _Changes extends _Part {
  const _Changes(this.changes);

  final List<_Change> changes;
}

/// The next words are sung at this time.
class _Song extends _Part {
  const _Song(this.kind, this.span);

  final Karaoke kind;
  final _Span span;
}

/// An event of a file, taken apart once, so that what it looks like at any moment is quickly worked out.
class StyledLine {
  StyledLine(this.event, this._file) : _style = _file.styleOf(event) {
    _Compiler(this).run();
  }

  final StyledEvent event;
  final StyledFile _file;
  final StyledStyle _style;
  final _parts = <_Part>[];

  /// Changes to where it is or how much of it can be seen, and to what it looks like.
  final _moves = <_Span>[];
  final _changes = <_Span>[];

  /// Whether it belongs to a place in the picture, as signs do.
  late bool isPlaced = event.isPlaced;

  /// Whether it makes room for other lines, and they for it.
  bool isYielding = true;

  bool isMovingAt(int moment) => _isWithin(_moves, moment) || isChangingAt(moment);

  /// Whether it looks different a moment later, apart from its place and its fading.
  bool isChangingAt(int moment) => _isWithin(_changes, moment);

  bool _isWithin(List<_Span> spans, int moment) {
    final at = moment - event.start;
    return spans.any((span) => at >= span.from && at < span.to);
  }

  /// The same number as long as it looks the same, apart from its place and its fading.
  int phaseAt(int moment) {
    final at = moment - event.start;
    var phase = 0;
    for (final span in _changes) {
      phase += (at >= span.from ? 1 : 0) + (at >= span.to ? 1 : 0);
    }
    return phase;
  }

  /// When it begins to change after [moment], or does so at once. Null when it stays as it is.
  int? changeAfter(int moment) => _edgeAfter(_moves.followedBy(_changes), moment);

  /// The same for its look, apart from its place and its fading.
  int? lookChangeAfter(int moment) => _edgeAfter(_changes, moment);

  int? _edgeAfter(Iterable<_Span> spans, int moment) {
    final at = moment - event.start;
    int? next;
    for (final span in spans) {
      for (final edge in [span.from, span.to]) {
        if (edge > at && (next == null || edge < next)) {
          next = edge;
        }
      }
    }
    return next == null || next + event.start >= event.end ? null : next + event.start;
  }

  StyledLook lookAt(int moment) {
    final at = moment - event.start;
    final pen = StyledPen.of(_style);
    final look = StyledLook._(pen, alignment: _style.alignment, wrapping: _file.wrapping);
    final now = _Moment(at, look);
    _scroll(now);
    _Song? song;
    var isNew = false;
    for (final part in _parts) {
      switch (part) {
        case _Changes(:final changes):
          for (final change in changes) {
            change(now, 1);
          }
        case _Song():
          song = part;
          isNew = true;
        case _Drawing(:final shape):
          look.runs.add(_newRun(at, pen, song, isFirst: isNew, shape: shape));
          isNew = false;
        case _Words(:final text):
          final last = look.runs.lastOrNull;
          if (!isNew && last != null && last.shape == null && last.pen.looksLike(pen)) {
            last.text += text;
          } else {
            look.runs.add(_newRun(at, pen, song, isFirst: isNew, text: text));
          }
          isNew = false;
      }
    }
    return look;
  }

  /// When the look changes in the middle of what is sung together, the rest waits until the end.
  static StyledRun _newRun(
    int at,
    StyledPen pen,
    _Song? song, {
    required bool isFirst,
    String text = '',
    StyledShapeCode? shape,
  }) {
    final (from, to) = switch (song) {
      null => (0, 0),
      _Song(kind: Karaoke.swept, :final span) when isFirst => (span.from, span.to),
      _Song(:final span) => isFirst ? (span.from, span.from) : (span.to, span.to),
    };
    return StyledRun(
      pen: pen.copy(),
      text: text,
      shape: shape,
      karaoke: song?.kind,
      sung: at >= to ? 1 : (at < from ? 0 : (at - from) / (to - from)),
    );
  }

  _Effect? _effect;

  void _scroll(_Moment now) {
    if (_effect case (:final direction, :final delay, :final top, :final bottom)) {
      now.look.scroll = (direction: direction, shift: now.at / delay, top: top, bottom: bottom);
      if (direction == StyledScrolling.left || direction == StyledScrolling.right) {
        now.look.wrapping = Wrapping.none;
      }
    }
  }
}

typedef _Effect = ({StyledScrolling direction, double delay, double top, double bottom});

/// More than this is never meant to be read. It would only stop everything else.
const _mostCodes = 4000;
const _mostLetters = 4000;

/// How far a glow may reach.
const _mostBlur = 100.0;
const _mostSoftness = 127;

/// What a code does, and whether that is only about where the line is and how much of it can be seen.
typedef _Code = ({_Change change, bool isMove});

/// Takes the text of an event apart. What it does not know it passes over.
class _Compiler {
  _Compiler(this._line)
    : _duration = _line.event.end - _line.event.start,
      _wrapping = _line._file.wrapping,
      _file = _line._file;

  final StyledLine _line;
  final StyledFile _file;
  final int _duration;

  /// The one in force, which decides what `\n` means.
  Wrapping _wrapping;

  /// Above 0 what is written are shapes.
  int _drawing = 0;
  double _lift = 0;

  /// Up to when the song has been handed out, and what the next words are to it.
  int _songAt = 0;
  _Song? _song;
  int _codes = 0;
  int _letters = 0;

  static final _openCodes = RegExp(r'(?<!\\)\{\\');
  static final _escape = RegExp(r'\\[Nnh{}]|\t');

  void run() {
    _readEffect();
    final text = _line.event.text;
    var at = 0;
    while (true) {
      final open = _findOpening(text, at);
      final close = open < 0 ? -1 : text.indexOf('}', open);
      // Codes that the end of a cut line is missing of are still no text.
      final start = open < 0 || close >= 0 ? open : text.indexOf(_openCodes, open);
      if (start < 0) {
        break;
      }

      _write(text.substring(at, start));
      final codes = text.substring(start + 1, close < 0 ? text.length : close);
      final changes = [for (final code in _read(codes)) code.change];
      if (changes.isNotEmpty) {
        _line._parts.add(_Changes(changes));
      }
      at = close < 0 ? text.length : close + 1;
    }
    _write(text.substring(at));
  }

  /// Shapes may be far longer than any text, so this has to be quick.
  static int _findOpening(String text, int from) {
    var at = text.indexOf('{', from);
    while (at > 0 && text[at - 1] == r'\') {
      at = text.indexOf('{', at + 1);
    }
    return at;
  }

  void _write(String text) {
    if (text.isEmpty || _letters >= _mostLetters) {
      return;
    }

    if (_song case final _Song song) {
      _line._parts.add(song);
      _song = null;
    }
    if (_drawing > 0) {
      _letters++;
      _line._parts.add(_Drawing((commands: text, scale: _scaleOf(_drawing), lift: _lift)));
      return;
    }

    final kept = text.length > _mostLetters - _letters ? text.substring(0, _mostLetters - _letters) : text;
    _letters += kept.length;
    final words = kept.replaceAllMapped(
      _escape,
      (escape) => switch (escape[0]!) {
        r'\N' => '\n',
        r'\n' => _wrapping == Wrapping.none ? '\n' : ' ',
        r'\h' => '\u00a0',
        r'\{' => '{',
        r'\}' => '}',
        _ => ' ',
      },
    );
    _line._parts.add(_Words(words));
  }

  /// Shapes come in finer dots the higher the number.
  static double _scaleOf(int number) => 1 / (1 << (number - 1).clamp(0, 30));

  List<_Code> _read(String codes, {bool isNested = false}) {
    final read = <_Code>[];
    var at = 0;
    while (_codes < _mostCodes) {
      final start = codes.indexOf(r'\', at);
      if (start < 0) {
        break;
      }

      final from = _skipSpaces(codes, start + 1);
      var end = from;
      while (end < codes.length && codes[end] != r'\' && codes[end] != '(') {
        end++;
      }
      _codes++;
      final values = <String>[];
      at = end < codes.length && codes[end] == '(' ? _readValues(codes, end + 1, values) : end;
      if (_compile(codes.substring(from, end), values, isNested: isNested) case final _Code code) {
        read.add(code);
      }
    }
    return read;
  }

  static int _skipSpaces(String text, int at) {
    var next = at;
    while (next < text.length && (text[next] == ' ' || text[next] == '\t')) {
      next++;
    }
    return next;
  }

  /// Values stand between commas. From the first code on the rest is one value, up to the end or the next `)`.
  /// Returns where reading goes on.
  static int _readValues(String codes, int start, List<String> values) {
    var at = start;
    while (true) {
      at = _skipSpaces(codes, at);
      var end = at;
      while (end < codes.length && codes[end] != ',' && codes[end] != r'\' && codes[end] != ')') {
        end++;
      }
      final isLast = end >= codes.length || codes[end] != ',';
      if (end < codes.length && codes[end] == r'\') {
        final close = codes.indexOf(')', end);
        end = close < 0 ? codes.length : close;
      }
      final value = codes.substring(at, end).trimRight();
      if (value.isNotEmpty) {
        values.add(value);
      }
      if (isLast) {
        return min(end + 1, codes.length);
      }

      at = end + 1;
    }
  }

  /// Names are followed by their value without anything in between, so what begins with the name of another one is
  /// looked for first.
  static const _names = [
    ...['xbord', 'ybord', 'xshad', 'yshad', 'fax', 'fay', 'iclip', 'blur', 'fscx', 'fscy', 'fsc', 'fsp', 'fs', 'bord'],
    ...['move', 'frx', 'fry', 'frz', 'fr', 'fn', 'alpha', 'an', 'a', 'pos', 'fade', 'fad', 'org', 't', 'clip', 'c'],
    ...['1c', '2c', '3c', '4c', '1a', '2a', '3a', '4a', 'r', 'be', 'b', 'i', 'kt', 'kf', 'K', 'ko', 'k', 'shad', 's'],
    ...['u', 'pbo', 'p', 'q', 'fe'],
  ];

  static final _namesByLetter = {
    for (final letter in {for (final name in _names) name[0]})
      letter: [..._names.where((name) => name.startsWith(letter))],
  };

  _Code? _compile(String code, List<String> bracketed, {required bool isNested}) {
    final name = code.isEmpty ? null : _namesByLetter[code[0]]?.where(code.startsWith).firstOrNull;
    if (name == null) {
      return null;
    }

    final direct = code.substring(name.length).trim();
    final values = [...bracketed, if (direct.isNotEmpty) direct];
    switch (name) {
      case 'pos' || 'move' || 'org' || 'fad' || 'fade' || 'clip' || 'iclip':
        final change = _compilePlacing(name, bracketed);
        return change == null ? null : (change: change, isMove: true);
      case 't':
        return isNested ? null : _compileAnimation(bracketed);
      case 'k' || 'K' || 'kf' || 'ko' || 'kt':
        _readSong(name, values.firstOrNull);
        return null;
      case 'p':
        _drawing = max(0, _readWhole(values) ?? 0);
        return null;
      case 'pbo':
        _lift = readNumber(values.firstOrNull ?? '');
        return null;
      case _:
        final change = _compileLook(name, values);
        return change == null ? null : (change: change, isMove: false);
    }
  }

  static int? _readWhole(List<String> values) => values.isEmpty ? null : readNumber(values.first).truncate();

  _Change? _compilePlacing(String name, List<String> values) {
    double number(int index) => readNumber(values[index]);
    int whole(int index) => number(index).truncate();
    switch ((name, values.length)) {
      case ('pos', 2):
        final place = (x: number(0), y: number(1));
        _line.isYielding = false;
        return (now, _) => now.look.place ??= place;
      case ('move', 4 || 6):
        _line.isYielding = false;
        return _compileMove([for (var i = 0; i < values.length; i++) number(i)]);
      case ('org', 2):
        final origin = (x: number(0), y: number(1));
        _line.isYielding = false;
        return (now, _) => now.look.origin ??= origin;
      case ('fad' || 'fade', 2):
        return _compileFade((255, 0, 255), (0, whole(0), _duration - whole(1), _duration));
      case ('fad' || 'fade', 7):
        final (t1, t2, t3, t4) = (whole(3), whole(4), whole(5), whole(6));
        final areFromEnds = t1 == -1 && t4 == -1;
        return _compileFade((
          whole(0),
          whole(1),
          whole(2),
        ), areFromEnds ? (0, t2, _duration - t3, _duration) : (t1, t2, t3, t4));
      case ('clip' || 'iclip', 4):
        final to = (left: number(0), top: number(1), right: number(2), bottom: number(3));
        final all = (left: 0.0, top: 0.0, right: _file.width.toDouble(), bottom: _file.height.toDouble());
        return (now, power) {
          final from = now.look.window ?? all;
          now.look
            ..isWindowInverted = name == 'iclip'
            ..window = (
              left: _mix(from.left, to.left, power),
              top: _mix(from.top, to.top, power),
              right: _mix(from.right, to.right, power),
              bottom: _mix(from.bottom, to.bottom, power),
            );
        };
      case ('clip' || 'iclip', 1 || 2):
        final stencil = (commands: values.last, scale: values.length == 1 ? 1.0 : _scaleOf(whole(0)), lift: 0.0);
        return (now, _) {
          if (now.look.stencil == null) {
            now.look
              ..stencil = stencil
              ..isStencilInverted = name == 'iclip';
          }
        };
      case _:
        return null;
    }
  }

  _Change _compileMove(List<double> values) {
    final [x1, y1, x2, y2, ...times] = values;
    var (from, to) = times.isEmpty ? (0, 0) : (times[0].truncate(), times[1].truncate());
    (from, to) = (min(from, to), max(from, to));
    if (to <= 0) {
      (from, to) = (0, _duration);
    }
    _note(_line._moves, from, to);
    return (now, _) {
      final done = _progress(now.at, from, to);
      now.look.place ??= (x: _mix(x1, x2, done), y: _mix(y1, y2, done));
    };
  }

  _Change _compileFade((int, int, int) levels, (int, int, int, int) times) {
    final (first, middle, last) = levels;
    final (t1, t2, t3, t4) = times;
    _note(_line._moves, t1, t2);
    _note(_line._moves, t3, t4);
    return (now, _) {
      if (now.look._hasFade) {
        return;
      }

      final level = now.at < t3
          ? _mix(first.toDouble(), middle.toDouble(), _progress(now.at, t1, t2))
          : _mix(middle.toDouble(), last.toDouble(), _progress(now.at, t3, t4));
      now.look
        .._hasFade = true
        ..fade = level.truncate().clamp(0, 255);
    };
  }

  _Code? _compileAnimation(List<String> values) {
    if (values.isEmpty || values.length > 4 || !values.last.contains(r'\')) {
      return null;
    }

    final numbers = [for (final value in values.take(values.length - 1)) readNumber(value)];
    final (from, end, pace) = switch (numbers) {
      [final from, final to, final pace] => (from.truncate(), to.truncate(), pace),
      [final from, final to] => (from.truncate(), to.truncate(), 1.0),
      [final pace] => (0, 0, pace),
      _ => (0, 0, 1.0),
    };
    final to = end == 0 ? _duration : end;
    final codes = _read(values.last, isNested: true);
    final isMove = codes.every((code) => code.isMove);
    _line.isYielding = false;
    _note(isMove ? _line._moves : _line._changes, from, to);
    return (
      isMove: isMove,
      change: (now, _) {
        final done = _progress(now.at, from, to);
        final power = done == 0 || done == 1 ? done : pow(done, max(0, pace)).toDouble();
        for (final code in codes) {
          code.change(now, power);
        }
      },
    );
  }

  static void _note(List<_Span> spans, int from, int to) {
    if (to >= from && to >= 0) {
      spans.add((from: from, to: to));
    }
  }

  /// In hundredths of a second.
  void _readSong(String name, String? value) {
    final length = (value == null ? 100 : readNumber(value)) * 10;
    if (name == 'kt') {
      _songAt = value == null ? 0 : length.truncate();
      return;
    }

    final kind = switch (name) {
      'k' => Karaoke.switched,
      'ko' => Karaoke.edged,
      _ => Karaoke.swept,
    };
    final span = (from: _songAt, to: _songAt + length.truncate());
    _songAt = span.to;
    _song = _Song(kind, span);
    if (kind == Karaoke.swept) {
      _note(_line._changes, span.from, span.to);
    } else {
      _note(_line._changes, span.from, span.from);
      _note(_line._changes, span.to, span.to);
    }
  }

  _Change? _compileLook(String name, List<String> values) {
    final value = values.isEmpty ? null : readNumber(values.first);
    final whole = _readWhole(values);
    switch (name) {
      case 'bord':
        return (now, power) => now.pen
          ..edgeX = value == null ? now.pen.style.outline : max(0, _mix(now.pen.edgeX, value, power))
          ..edgeY = value == null ? now.pen.style.outline : max(0, _mix(now.pen.edgeY, value, power));
      case 'xbord':
        return (now, power) =>
            now.pen.edgeX = value == null ? now.pen.style.outline : max(0, _mix(now.pen.edgeX, value, power));
      case 'ybord':
        return (now, power) =>
            now.pen.edgeY = value == null ? now.pen.style.outline : max(0, _mix(now.pen.edgeY, value, power));
      case 'shad':
        return (now, power) => now.pen
          ..shadowX = value == null ? now.pen.style.shadow : max(0, _mix(now.pen.shadowX, value, power))
          ..shadowY = value == null ? now.pen.style.shadow : max(0, _mix(now.pen.shadowY, value, power));
      case 'xshad':
        return (now, power) =>
            now.pen.shadowX = value == null ? now.pen.style.shadow : _mix(now.pen.shadowX, value, power);
      case 'yshad':
        return (now, power) =>
            now.pen.shadowY = value == null ? now.pen.style.shadow : _mix(now.pen.shadowY, value, power);
      case 'blur':
        return (now, power) => now.pen.blur = _mix(now.pen.blur, value ?? 0, power).clamp(0, _mostBlur).toDouble();
      case 'be':
        return (now, power) => now.pen.softness = value == null
            ? 0
            : (_mix(now.pen.softness.toDouble(), value, power) + 0.5).truncate().clamp(0, _mostSoftness);
      case 'fax':
        return (now, power) => now.pen.leanX = value == null ? 0 : _mix(now.pen.leanX, value, power);
      case 'fay':
        return (now, power) => now.pen.leanY = value == null ? 0 : _mix(now.pen.leanY, value, power);
      case 'frx':
        return (now, power) => now.pen.angleX = value == null ? 0 : _mix(now.pen.angleX, value, power);
      case 'fry':
        return (now, power) => now.pen.angleY = value == null ? 0 : _mix(now.pen.angleY, value, power);
      case 'frz' || 'fr':
        return (now, power) =>
            now.pen.angleZ = value == null ? now.pen.style.angle : _mix(now.pen.angleZ, value, power);
      case 'fscx':
        return (now, power) =>
            now.pen.scaleX = value == null ? now.pen.style.scaleX : max(0, _mix(now.pen.scaleX, value / 100, power));
      case 'fscy':
        return (now, power) =>
            now.pen.scaleY = value == null ? now.pen.style.scaleY : max(0, _mix(now.pen.scaleY, value / 100, power));
      case 'fsc':
        return (now, _) => now.pen
          ..scaleX = now.pen.style.scaleX
          ..scaleY = now.pen.style.scaleY;
      case 'fsp':
        return (now, power) =>
            now.pen.spacing = value == null ? now.pen.style.spacing : _mix(now.pen.spacing, value, power);
      case 'fs':
        return _compileSize(values.firstOrNull);
      case 'fn':
        final family = values.isEmpty || values.first == '0' ? null : values.first;
        return (now, _) => now.pen.family = family ?? now.pen.style.family;
      case 'b':
        final weight = switch (whole) {
          0 => StyledPen.plainWeight,
          1 => StyledPen.boldWeight,
          final int exact when exact >= 100 => min(exact, 1000),
          _ => null,
        };
        return (now, _) =>
            now.pen.weight = weight ?? (now.pen.style.isBold ? StyledPen.boldWeight : StyledPen.plainWeight);
      case 'i':
        return (now, _) => now.pen.isItalic = _isOn(whole) ?? now.pen.style.isItalic;
      case 'u':
        return (now, _) => now.pen.isUnderlined = _isOn(whole) ?? now.pen.style.isUnderlined;
      case 's':
        return (now, _) => now.pen.isStruckOut = _isOn(whole) ?? now.pen.style.isStruckOut;
      case 'c' || '1c' || '2c' || '3c' || '4c':
        return _compileColor(name == 'c' ? 0 : int.parse(name[0]) - 1, values.firstOrNull);
      case 'alpha':
        return _compileClearness(const [0, 1, 2, 3], values.firstOrNull);
      case '1a' || '2a' || '3a' || '4a':
        return _compileClearness([int.parse(name[0]) - 1], values.firstOrNull);
      case 'an':
        return _compileAlignment(whole != null && whole >= 1 && whole <= 9 ? whole : null);
      case 'a':
        final isKnown = whole != null && whole >= 1 && whole <= 11;
        return _compileAlignment(isKnown ? mapOldAlignment(whole & 3 == 0 ? 5 : whole) : null);
      case 'q':
        final wrapping = whole != null && whole >= 0 && whole <= 3 ? Wrapping.of(whole) : _file.wrapping;
        _wrapping = wrapping;
        return (now, _) => now.look.wrapping = wrapping;
      case 'r':
        final style = values.isEmpty ? null : _file.findStyle(values.first);
        return (now, _) => now.pen.reset(style ?? _line._style);
      case 'fe':
        return (now, _) => now.pen.isDirectionFree = whole == null ? now.pen.style.isDirectionFree : whole == -1;
      case _:
        return null;
    }
  }

  static bool? _isOn(int? value) => switch (value) {
    0 => false,
    1 => true,
    _ => null,
  };

  _Change _compileSize(String? text) {
    final value = readNumber(text ?? '');
    final isStep = text != null && (text.startsWith('+') || text.startsWith('-'));
    return (now, power) {
      final size = isStep ? now.pen.size * (1 + power * value / 10) : _mix(now.pen.size, value, power);
      now.pen.size = text == null || size <= 0 ? now.pen.style.size : min(size, styledLimit.toDouble());
    };
  }

  static final _hex = RegExp(r'^[&H]*\s*([0-9a-fA-F]+)');

  static int _readHex(String text) => int.tryParse(_hex.firstMatch(text)?[1] ?? '', radix: 16)?.toSigned(32) ?? 0;

  _Change _compileColor(int index, String? text) {
    final color = text == null ? null : readColor(_readHex(text), isOld: _file.hasOldColors);
    return (now, power) {
      final colors = now.pen.colors;
      colors[index] = color == null
          ? now.pen.style.colors[index]
          : (power == 1 ? color : _mixColors(colors[index], color, power));
    };
  }

  static int _mixColors(int from, int to, double power) {
    int part(int shift) =>
        _mix((from >> shift & 0xFF).toDouble(), (to >> shift & 0xFF).toDouble(), power).round().clamp(0, 255) << shift;
    return part(16) | part(8) | part(0);
  }

  _Change _compileClearness(List<int> indexes, String? text) {
    final value = text == null ? null : _readHex(text) & 0xFF;
    return (now, power) {
      final clearness = now.pen.clearness;
      for (final index in indexes) {
        clearness[index] = value == null
            ? now.pen.style.clearness[index]
            : _mix(clearness[index].toDouble(), value.toDouble(), power).round().clamp(0, 255);
      }
    };
  }

  /// The first one counts for the whole line.
  _Change _compileAlignment(int? alignment) => (now, _) {
    if (!now.look._hasAlignment) {
      now.look
        .._hasAlignment = true
        ..alignment = alignment ?? now.pen.style.alignment;
    }
  };

  /// Lines may run across the screen like news, or up and down like credits. The numbers behind the name say how many
  /// milliseconds each dot takes, and between which heights it can be seen.
  void _readEffect() {
    final [name, ...values] = _line.event.effect.split(';');
    final numbers = [for (final value in values) readNumber(value)];
    _line._effect = switch ((name.trim().toLowerCase(), numbers)) {
      ('banner', [final delay, ...final rest]) => (
        direction: rest.isNotEmpty && rest.first != 0 ? StyledScrolling.right : StyledScrolling.left,
        delay: max(1, delay),
        top: 0,
        bottom: 0,
      ),
      ('scroll up' || 'scroll down', [final y1, final y2, final delay, ...]) => (
        direction: name.trim().toLowerCase() == 'scroll up' ? StyledScrolling.up : StyledScrolling.down,
        delay: max(1, delay),
        top: min(y1, y2),
        bottom: max(y1, y2),
      ),
      _ => null,
    };
    if (_line._effect != null) {
      _line
        ..isPlaced = true
        ..isYielding = false;
      _note(_line._moves, 0, _duration);
    }
  }
}

double _mix(double from, double to, double power) => power == 1 ? to : from * (1 - power) + to * power;

/// How far something has come that begins and ends at these times, from 0 to 1.
double _progress(int at, int from, int to) => at >= to ? 1 : (at <= from ? 0 : (at - from) / (to - from));
