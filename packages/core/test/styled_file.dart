import 'dart:convert';
import 'dart:typed_data';

import 'package:core/core.dart';

/// Writes subtitles in ASS around [events], of which each is a line with its codes.
Uint8List newStyled(
  List<String> events, {
  String info = 'PlayResX: 1280\nPlayResY: 720',
  List<String> styles = const ['Style: Default,Arial,40,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0'],
}) => utf8.encode('''
[Script Info]
ScriptType: v4.00+
$info

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
${styles.map((style) => style.split(',').length > 11 ? style : '$style,100,100,0,0,1,2,2,2,40,40,30,1').join('\n')}

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
${events.map((event) => event.contains(RegExp('^(Dialogue|Comment):')) ? event : newEvent(event)).join('\n')}
''');

/// A line that is there from the first to the eleventh second, unless told otherwise.
String newEvent(
  String text, {
  String start = '0:00:01.00',
  String end = '0:00:11.00',
  int layer = 0,
  String style = 'Default',
  String margins = '0,0,0',
  String effect = '',
}) => 'Dialogue: $layer,$start,$end,$style,,$margins,$effect,$text';

StyledFile readStyled(
  List<String> events, {
  String info = 'PlayResX: 1280\nPlayResY: 720',
  List<String>? styles,
  bool isHd = false,
}) => StyledFile.read(
  styles == null ? newStyled(events, info: info) : newStyled(events, info: info, styles: styles),
  isHd: isHd,
);

/// The line that [text] makes.
StyledLine readLine(String text, {String info = 'PlayResX: 1280\nPlayResY: 720', String effect = '', String? style}) {
  final file = readStyled(
    [newEvent(text, effect: effect)],
    info: info,
    styles: style == null ? null : [style],
  );
  return StyledLine(file.events.single, file);
}

/// A font that says all about itself but has no letters.
Uint8List newFont({
  String family = 'Test',
  String? fullName,
  String? postScriptName,
  int weight = 400,
  bool isBold = false,
  bool isItalic = false,
  bool isPostScript = false,
  bool isSymbol = false,
  (int, int) reach = (900, 300),
  int filling = 0,
}) {
  final names = [(1, family), (4, fullName ?? family), if (postScriptName != null) (6, postScriptName)];
  final texts = [
    for (final (_, name) in names)
      [
        for (final letter in name.codeUnits) ...[letter >> 8, letter & 0xFF],
      ],
  ];
  var at = 0;
  final name = _Bytes()..add16([0, names.length, 6 + names.length * 12]);
  for (final (index, (kind, _)) in names.indexed) {
    name.add16([3, 1, 0x409, kind, texts[index].length, at]);
    at += texts[index].length;
  }
  texts.forEach(name.add);
  final os2 = Uint8List(96);
  ByteData.sublistView(os2)
    ..setUint16(4, weight)
    ..setInt16(26, 50)
    ..setInt16(28, 260)
    ..setUint16(62, (isBold ? 0x20 : 0) | (isItalic ? 1 : 0))
    ..setInt16(70, -120)
    ..setUint16(74, reach.$1)
    ..setUint16(76, reach.$2);
  final head = Uint8List(54);
  ByteData.sublistView(head)
    ..setUint32(8, Object.hash(family, weight, isBold, isItalic, filling) & 0xFFFFFFFF)
    ..setUint16(18, 1000);
  final post = Uint8List(32);
  ByteData.sublistView(post)
    ..setInt16(8, -100)
    ..setInt16(10, 60);
  final tables = {
    'OS/2': os2,
    if (isPostScript) 'CFF ': Uint8List(8) else 'glyf': Uint8List(8 + filling),
    'cmap': (_Bytes()..add16([0, 1, 3, isSymbol ? 0 : 1, 0, 12])).take(),
    'head': head,
    'hhea': Uint8List(36),
    'hmtx': Uint8List(4),
    'maxp': Uint8List(6),
    'name': name.take(),
    'post': post,
  };
  final file = _Bytes()
    ..add16(isPostScript ? [0x4F54, 0x544F] : [1, 0])
    ..add16([tables.length, 0, 0, 0]);
  var start = 12 + tables.length * 16;
  for (final MapEntry(key: tag, value: table) in tables.entries) {
    file
      ..add(tag.codeUnits)
      ..add32([0, start, table.length]);
    start += table.length;
  }
  tables.values.forEach(file.add);
  return file.take();
}

/// Several fonts in one file.
Uint8List newCollection(List<Uint8List> fonts) {
  final header = 12 + fonts.length * 4;
  final starts = <int>[];
  var at = header;
  for (final font in fonts) {
    starts.add(at);
    at += font.length;
  }
  final file = _Bytes()..add32([0x74746366, 0x10000, fonts.length, ...starts]);
  for (final (index, font) in fonts.indexed) {
    final moved = Uint8List.fromList(font);
    final data = ByteData.sublistView(moved);
    for (var table = 0; table < data.getUint16(4); table++) {
      final entry = 12 + table * 16 + 8;
      data.setUint32(entry, data.getUint32(entry) + starts[index]);
    }
    file.add(moved);
  }
  return file.take();
}

class _Bytes {
  final _bytes = BytesBuilder();

  void add(List<int> bytes) => _bytes.add(bytes);

  void add16(List<int> values) => values.forEach(((int value) => add([value >> 8 & 0xFF, value & 0xFF])));

  void add32(List<int> values) => add16([
    for (final value in values) ...[value >> 16, value & 0xFFFF],
  ]);

  Uint8List take() => _bytes.takeBytes();
}
