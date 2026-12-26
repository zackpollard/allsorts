import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../../constants.dart';
import '../inner_subtitles.dart';

/// Subtitles in ASS or SSA, as their makers wrote them: with fonts, colours, places and movement of their own.
///
/// How such files are to be understood is written down nowhere. What counts is what libass makes of them, which nearly
/// every other player uses, down to its oddities. Nothing in a file can make reading it fail.
class StyledFile {
  StyledFile._({
    required this.width,
    required this.height,
    required this.layout,
    required this.wrapping,
    required this.isEdgeScaled,
    required this.hasKerning,
    required this.hasOldColors,
    required List<StyledStyle> styles,
    required this.events,
    required this.fonts,
  }) : _styles = {for (final style in styles) style.name: style} {
    _noteFamilies(events);
  }

  /// [isHd] says whether the video has the colours of HD (BT.709).
  factory StyledFile.read(Uint8List bytes, {bool isHd = false}) =>
      _Reader(isHd: isHd).read(utf8.decode(bytes, allowMalformed: true));

  /// Size of the canvas that all places and lengths in the file are meant for.
  final int width;
  final int height;

  /// Size of the video the file was made for, if it says so.
  final ({int width, int height})? layout;
  final Wrapping wrapping;

  /// Whether edges, shadows and glows grow with the picture, as letters do. They otherwise count in dots of the video.
  final bool isEdgeScaled;
  final bool hasKerning;

  /// See [readColor].
  final bool hasOldColors;

  /// By their names. Of several with the same one the last counts.
  final Map<String, StyledStyle> _styles;

  /// In the order of time.
  final List<StyledEvent> events;

  /// Grows when some came in between others with [add]. Whoever goes through them in order has to begin anew then.
  int get shuffles => _shuffles;
  int _shuffles = 0;

  /// Font files that lie in the subtitles themselves.
  final List<Uint8List> fonts;

  /// All fonts that the lines ask for, in small letters. Found while reading, since that takes its time too.
  final families = <String>{};

  void _noteFamilies(Iterable<StyledEvent> events) {
    for (final event in events) {
      families
        ..add(normalizeFamily(styleOf(event).family))
        ..addAll(_familyTag.allMatches(event.text).map((match) => normalizeFamily(match[1]!)))
        ..addAll([
          for (final match in _styleTag.allMatches(event.text))
            if (findStyle(match[1]!.trim()) case final StyledStyle style) normalizeFamily(style.family),
        ]);
    }
    families.remove('');
  }

  /// What came with [add], by its start and its place in the file, and how many letters that is.
  final _added = <(int, int)>{};
  int _letters = 0;

  /// Takes in lines that come out of a video while it plays, as [InnerCue] has them. Those that are there already stay
  /// once. When they become more than a TV has room for, only those around the new ones stay.
  void add(Iterable<InnerPiece> pieces) {
    final last = events.lastOrNull;
    final come = [
      for (final cue in pieces.whereType<InnerCue>())
        if (_Reader.readInner(cue) case final StyledEvent event when _added.add((event.start, event.order))) event,
    ]..sort(_compare);
    if (come.isEmpty) {
      return;
    }

    events.addAll(come);
    if (last != null && _compare(come.first, last) < 0) {
      events.sort(_compare);
      _shuffles++;
    }
    _noteFamilies(come);
    _letters = come.fold(_letters, (sum, event) => sum + event.text.length);
    if (_letters > innerStyledLetters) {
      _keepAround(come.first.start, come.last.start);
    }
  }

  void _keepAround(int from, int to) {
    final kept = innerStyledKept.inMilliseconds;
    events.retainWhere((event) => event.end >= from - kept && event.start <= to + kept);
    _added.retainAll({for (final event in events) (event.start, event.order)});
    _letters = events.fold(0, (sum, event) => sum + event.text.length);
    _shuffles++;
  }

  static int _compare(StyledEvent a, StyledEvent b) =>
      a.start != b.start ? a.start.compareTo(b.start) : a.order.compareTo(b.order);

  StyledStyle? findStyle(String name) => _styles[name];

  /// What a line gets whose style is not there.
  StyledStyle styleOf(StyledEvent event) => findStyle(event.style) ?? findStyle(defaultStyle) ?? const StyledStyle();

  static const defaultStyle = 'Default';
}

String normalizeFamily(String family) => family.trim().replaceFirst('@', '').toLowerCase();

/// Fonts for text from top to bottom have an `@` before their name.
bool isVertical(String family) => family.startsWith('@');

enum Wrapping {
  /// Lines of about the same length.
  even,

  /// Each line as full as it gets.
  full,

  /// Only where the file breaks them.
  none;

  static Wrapping of(int number) => switch (number) {
    1 => full,
    2 => none,
    _ => even,
  };
}

/// What is around the letters.
enum StyledEdge {
  outline,

  /// A box behind every line, as wide as the words.
  box,

  /// A single box behind all lines.
  block,
}

class StyledStyle {
  const StyledStyle({
    this.name = StyledFile.defaultStyle,
    this.family = 'Arial',
    this.size = 18,
    this.colors = const [0xFFFFFF, 0xFFFF00, 0, 0],
    this.clearness = const [0, 0, 0, 128],
    this.isBold = false,
    this.isItalic = false,
    this.isUnderlined = false,
    this.isStruckOut = false,
    this.scaleX = 1,
    this.scaleY = 1,
    this.spacing = 0,
    this.angle = 0,
    this.edge = StyledEdge.outline,
    this.outline = 2,
    this.shadow = 3,
    this.alignment = 2,
    this.marginLeft = 20,
    this.marginRight = 20,
    this.marginVertical = 20,
    this.isDirectionFree = false,
  });

  final String name;
  final String family;
  final double size;

  /// Of the letters, of those that karaoke has not reached yet, of the edge and of the shadow, as `0xRRGGBB`.
  final List<int> colors;

  /// How much shines through each of them, from 0 for nothing to 255 for everything.
  final List<int> clearness;
  final bool isBold;
  final bool isItalic;
  final bool isUnderlined;
  final bool isStruckOut;
  final double scaleX;
  final double scaleY;
  final double spacing;
  final double angle;
  final StyledEdge edge;
  final double outline;
  final double shadow;

  /// As on a number pad: 1 is at the bottom left and 9 at the top right.
  final int alignment;
  final int marginLeft;
  final int marginRight;
  final int marginVertical;

  /// Whether the words say in which direction they are written. It is from left to right otherwise.
  final bool isDirectionFree;
}

/// One or more lines that come and go together.
class StyledEvent {
  const StyledEvent({
    required this.start,
    required this.end,
    required this.text,
    this.layer = 0,
    this.order = 0,
    this.style = StyledFile.defaultStyle,
    this.effect = '',
    this.isPlaced = false,
    this.marginLeft = 0,
    this.marginRight = 0,
    this.marginVertical = 0,
  });

  /// In milliseconds.
  final int start;
  final int end;

  /// With all its codes.
  final String text;

  /// Higher ones cover lower ones. Those in the same layer make room for each other.
  final int layer;

  /// The place in the file.
  final int order;
  final String style;
  final String effect;

  /// Whether its codes put it somewhere in the picture or cut it there, as those of signs do.
  final bool isPlaced;

  /// 0 for that of the style.
  final int marginLeft;
  final int marginRight;
  final int marginVertical;
}

final _familyTag = RegExp(r'\\fn\s*([^\\})]+)');
final _styleTag = RegExp(r'\\r([^\\})]+)');
final _placeTag = RegExp(r'\\(?:pos|move|i?clip|org|p)');
final _lineBreak = RegExp(r'\r\n|\n|\r');

const _styleFormat =
    'Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, '
    'StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, '
    'Encoding';
const _oldStyleFormat =
    'Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, '
    'Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding';
const _eventFormat = 'Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text';
const _oldEventFormat = 'Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text';

const _sections = {'[script info]', '[v4 styles]', '[v4+ styles]', '[events]', '[fonts]', '[graphics]'};

/// What a canvas is taken to be that no file gives a size for.
const _defaultCanvas = (width: 384, height: 288);

/// Nothing in a file that makes sense is larger than this. Beyond it, sums would lose their meaning.
const styledLimit = 1000000;

class _Reader {
  _Reader({required this.isHd});

  final bool isHd;
  final _info = <String, String>{};
  final _styles = <StyledStyle>[];
  final _events = <StyledEvent>[];
  final _fonts = <Uint8List>[];
  final _font = StringBuffer();

  /// SSA is the older format, in which some fields mean something else.
  bool _isOld = false;
  List<String>? _styleFields;
  List<String>? _eventFields;

  /// A file that lists its fields in an order of its own comes from a tool that scales edges without saying so.
  bool _hasOwnFields = false;

  StyledFile read(String text) {
    var section = '';
    for (final line in text.replaceFirst('\uFEFF', '').split(_lineBreak)) {
      if (_findSection(line, isInFont: section == '[fonts]') case final String next) {
        section = next;
        _isOld = switch (section) {
          '[v4 styles]' => true,
          '[v4+ styles]' => false,
          _ => _isOld,
        };
        continue;
      }

      switch (section) {
        case '[script info]':
          _readInfo(line);
        case '[v4 styles]' || '[v4+ styles]':
          _readStyleLine(line);
        case '[events]':
          _readEventLine(line);
        case '[fonts]':
          _readFontLine(line);
      }
    }
    _endFont();
    _events.sort(StyledFile._compare);
    final (:width, :height) = _findCanvas();
    final (across, down) = (_readInt(_info['layoutresx']), _readInt(_info['layoutresy']));
    return StyledFile._(
      width: width,
      height: height,
      layout: across > 0 && down > 0 ? (width: across, height: down) : null,
      wrapping: Wrapping.of(_readInt(_info['wrapstyle'])),
      isEdgeScaled: _readFlag('scaledborderandshadow') ?? _hasOwnFields,
      hasKerning: _readFlag('kerning') ?? false,
      hasOldColors: _hasOldColors,
      styles: _styles,
      events: _events,
      fonts: _fonts,
    );
  }

  /// The letters of a font may look like the start of a section.
  static String? _findSection(String line, {required bool isInFont}) {
    final name = line.startsWith('[') ? line.trim().toLowerCase() : '';
    return name.endsWith(']') && (!isInFont || _sections.contains(name)) ? name : null;
  }

  void _readInfo(String line) {
    final colon = line.indexOf(':');
    if (colon > 0 && !line.startsWith(';')) {
      _info[line.substring(0, colon).trim().toLowerCase()] = line.substring(colon + 1).trim();
    }
  }

  bool? _readFlag(String name) => switch (_info[name]) {
    null => null,
    final value => value.toLowerCase().startsWith('yes') || _readInt(value) > 0,
  };

  /// Files that do not say which colours they mean come from before there were others.
  bool get _hasOldColors => isHd && const ['', 'tv.601'].contains((_info['ycbcr matrix'] ?? '').toLowerCase());

  ({int width, int height}) _findCanvas() {
    final (width, height) = (_readInt(_info['playresx']), _readInt(_info['playresy']));
    return switch ((width > 0, height > 0)) {
      (true, true) => (width: width, height: height),
      (true, false) => (width: width, height: width == 1280 ? 1024 : max(1, width * 3 ~/ 4)),
      (false, true) => (width: height == 1024 ? 1280 : max(1, height * 4 ~/ 3), height: height),
      (false, false) => _defaultCanvas,
    };
  }

  void _readStyleLine(String line) {
    final expected = _isOld ? _oldStyleFormat : _styleFormat;
    if (line.startsWith('Format:')) {
      _styleFields = _readFields(line, expected: expected);
    } else if (line.startsWith('Style:')) {
      final fields = _splitFields(line.substring(6), _styleFields ?? _splitNames(expected));
      _styles.add(_readStyle(fields));
    }
  }

  void _readEventLine(String line) {
    final expected = _isOld ? _oldEventFormat : _eventFormat;
    if (line.startsWith('Format:')) {
      _eventFields = _readFields(line, expected: expected);
    } else if (line.startsWith('Dialogue:')) {
      final fields = _splitFields(line.substring(9), _eventFields ?? _splitNames(expected));
      final event = _readEvent(
        fields,
        order: _events.length,
        start: _readTime(fields['start']),
        end: _readTime(fields['end']),
      );
      if (event.end > event.start && event.text.isNotEmpty) {
        _events.add(event);
      }
    }
  }

  List<String> _readFields(String line, {required String expected}) {
    final names = _splitNames(line.substring(7));
    _hasOwnFields = _hasOwnFields || names.join(',') != _splitNames(expected).join(',');
    return names;
  }

  static List<String> _splitNames(String format) => [
    for (final name in format.split(','))
      switch (name.trim().toLowerCase()) {
        'actor' => 'name',
        final known => known,
      },
  ];

  /// The last field may have commas of its own.
  static Map<String, String> _splitFields(String line, List<String> names) {
    final fields = <String, String>{};
    var at = 0;
    for (final (index, name) in names.indexed) {
      if (at > line.length) {
        break;
      }

      final comma = index == names.length - 1 ? -1 : line.indexOf(',', at);
      final end = comma < 0 ? line.length : comma;
      final value = line.substring(at, end);
      fields[name] = name == 'text' ? _trimEnd(value) : value.trimLeft();
      at = end + 1;
    }
    return fields;
  }

  /// All other spaces count when lines are broken and put in the middle.
  static String _trimEnd(String text) {
    var end = text.length;
    while (end > 0 && ' \t'.contains(text[end - 1])) {
      end--;
    }
    return text.substring(0, end);
  }

  StyledStyle _readStyle(Map<String, String> fields) {
    const usual = StyledStyle();
    int whole(String name) => _readInt(fields[name]);
    double number(String name, {double initial = 0}) =>
        fields[name] == null ? initial : readNumber(fields[name]!, initial: 0);
    final colors = [
      for (final name in ['primarycolour', 'secondarycolour', _isOld ? 'backcolour' : 'outlinecolour', 'backcolour'])
        _readInt(fields[name]),
    ];
    final clearness = _isOld ? whole('alphalevel').clamp(0, 255) : 0;
    final name = (fields['name'] ?? '').trimRight().replaceFirst(RegExp(r'^\*+'), '');
    return StyledStyle(
      name: name.isEmpty ? StyledFile.defaultStyle : name,
      family: fields['fontname']?.trimRight() ?? usual.family,
      size: number('fontsize'),
      colors: [for (final color in colors) readColor(color, isOld: _hasOldColors)],
      clearness: _isOld
          ? [clearness, clearness, clearness, usual.clearness.last]
          : [for (final color in colors) color >> 24 & 0xFF],
      isBold: whole('bold') != 0,
      isItalic: whole('italic') != 0,
      isUnderlined: whole('underline') != 0,
      isStruckOut: whole('strikeout') != 0,
      scaleX: max(0, number('scalex', initial: 100)) / 100,
      scaleY: max(0, number('scaley', initial: 100)) / 100,
      spacing: max(0, number('spacing')),
      angle: number('angle'),
      edge: switch (whole('borderstyle')) {
        3 => StyledEdge.box,
        4 => StyledEdge.block,
        _ => StyledEdge.outline,
      },
      outline: max(0, number('outline')),
      shadow: max(0, number('shadow')),
      alignment: _isOld ? _readOldAlignment(whole('alignment')) : _readAlignment(whole('alignment')),
      marginLeft: whole('marginl'),
      marginRight: whole('marginr'),
      marginVertical: whole('marginv'),
      isDirectionFree: whole('encoding') == -1,
    );
  }

  static int _readAlignment(int number) => switch (number.abs()) {
    0 => 2,
    > 9 => (number.abs() - 1) % 3 + 7,
    final known => known,
  };

  static int _readOldAlignment(int number) => mapOldAlignment(switch (number) {
    8 => 3,
    4 => 11,
    _ => number,
  });

  static final _innerFields = _splitNames('Order, Layer, Style, Name, MarginL, MarginR, MarginV, Effect, Text');

  static StyledEvent? readInner(InnerCue cue) {
    final (start, end) = (cue.start.inMilliseconds, cue.end?.inMilliseconds ?? 0);
    final fields = _splitFields(cue.text, _innerFields);
    return end <= start || (fields['text'] ?? '').isEmpty
        ? null
        : _readEvent(fields, order: _readInt(fields['order']), start: start, end: end);
  }

  static StyledEvent _readEvent(
    Map<String, String> fields, {
    required int order,
    required int start,
    required int end,
  }) => StyledEvent(
    layer: _readInt(fields['layer']),
    order: order,
    start: start,
    end: end,
    style: switch ((fields['style'] ?? '').trimRight().replaceFirst(RegExp(r'^\*+'), '')) {
      final name when name.toLowerCase() == 'default' => StyledFile.defaultStyle,
      final name => name,
    },
    effect: fields['effect']?.trimRight() ?? '',
    marginLeft: _readInt(fields['marginl']),
    marginRight: _readInt(fields['marginr']),
    marginVertical: _readInt(fields['marginv']),
    text: fields['text'] ?? '',
    isPlaced: _placeTag.hasMatch(fields['text'] ?? ''),
  );

  static final _time = RegExp(r'^\s*(\d{1,4}):(\d{1,4}):(\d{1,4})[.:](\d{1,3})');

  static int _readTime(String? text) {
    final match = _time.firstMatch(text ?? '');
    if (match == null) {
      return 0;
    }

    final [hours, minutes, seconds, part] = [for (var i = 1; i <= 4; i++) int.parse(match[i]!)];
    return ((hours * 60 + minutes) * 60 + seconds) * 1000 + part * (match[4]!.length > 2 ? 1 : 10);
  }

  void _readFontLine(String line) {
    if (line.startsWith('fontname:')) {
      _endFont();
    } else {
      _font.write(line.trim());
    }
  }

  /// Six bits.
  static int _readLetter(String letters, int at) => letters.codeUnitAt(at) - 33 & 63;

  /// Four letters stand for three bytes.
  void _endFont() {
    final letters = _font.toString();
    _font.clear();
    if (letters.length < 2 || letters.length % 4 == 1) {
      return;
    }

    final bytes = Uint8List(letters.length * 3 ~/ 4);
    for (var at = 0; at < bytes.length; at++) {
      final first = at * 4 ~/ 3;
      final value = _readLetter(letters, first) << 6 | _readLetter(letters, first + 1);
      bytes[at] = value >> 4 - at % 3 * 2;
    }
    _fonts.add(bytes);
  }
}

/// SSA counts from the bottom to the top and then the middle.
int mapOldAlignment(int number) {
  final across = (number & 3).clamp(1, 3);
  return switch (number & 12) {
    4 => across + 6,
    8 => across + 3,
    _ => across,
  };
}

/// Turns the colour of a file, which is the other way round, into `0xRRGGBB`.
///
/// The first players mixed all colours as DVDs do (BT.601), also into videos in HD, which come out differently. Makers
/// chose what looked right with that. Without it, what they put over a wall stands out from the wall.
int readColor(int color, {required bool isOld}) {
  final (red, green, blue) = (color & 0xFF, color >> 8 & 0xFF, color >> 16 & 0xFF);
  if (!isOld) {
    return red << 16 | green << 8 | blue;
  }

  final light = 0.299 * red + 0.587 * green + 0.114 * blue;
  final (redder, bluer) = ((red - light) / 1.402, (blue - light) / 1.772);
  int part(double value) => value.round().clamp(0, 255);
  return part(light + 1.5748 * redder) << 16 |
      part(light - 0.4681 * redder - 0.1873 * bluer) << 8 |
      part(light + 1.8556 * bluer);
}

final _wholeNumber = RegExp(r'^\s*(?:&[hH]|0[xX])([0-9a-fA-F]+)|^\s*([+-]?\d+)');

/// What does not begin with a number is 0.
int _readInt(String? text) {
  final match = _wholeNumber.firstMatch(text ?? '');
  return switch ((match?[1], match?[2])) {
    (final String hex, _) => _keepBits(int.tryParse(hex, radix: 16)),
    (_, final String digits) => _keepBits(int.tryParse(digits)),
    _ => 0,
  };
}

/// Colours need 32 bits. Sizes and places that large would only cost time.
int _keepBits(int? number) => number == null ? 0 : number.toSigned(32);

final _number = RegExp(r'^\s*[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?');

/// The number that [text] begins with.
double readNumber(String text, {double initial = 0}) {
  final match = _number.firstMatch(text);
  final number = match == null ? null : double.tryParse(match[0]!.trim());
  return (number ?? initial).clamp(-styledLimit, styledLimit).toDouble();
}
