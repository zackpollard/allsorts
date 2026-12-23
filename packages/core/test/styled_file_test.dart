import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'styled_file.dart';

StyledFile _read(String text) => StyledFile.read(utf8.encode(text));

void main() {
  group('The canvas', () {
    for (final (info, width, height) in [
      ('PlayResX: 1920\nPlayResY: 1080', 1920, 1080),
      ('', 384, 288),
      ('PlayResX: 640', 640, 480),
      ('PlayResY: 480', 640, 480),
      ('PlayResX: 1280', 1280, 1024),
      ('PlayResX: -5\nPlayResY: many', 384, 288),
    ]) {
      test('is $width by $height with "$info"', () {
        final sut = readStyled(['Hello'], info: info);

        expect((sut.width, sut.height), (width, height));
      });
    }
  });

  test('says how it is to be shown', () {
    final sut = readStyled([
      'Hello',
    ], info: 'WrapStyle: 2\nScaledBorderAndShadow: yes\nKerning: yes\nLayoutResX: 1920\nLayoutResY: 1080');

    expect((sut.wrapping, sut.isEdgeScaled, sut.hasKerning), (Wrapping.none, true, true));
    expect(sut.layout, (width: 1920, height: 1080));
  });

  test('has the looks of its lines', () {
    final sut = readStyled(
      ['Hello'],
      styles: [
        'Style: Default,My Font,52,&H80112233,&H00445566,&H000000FF,&HFF00FF00,-1,0,-1,0,50,200,3,10,3,1.5,4,9,1,2,3,-1',
      ],
    );

    final style = sut.styleOf(sut.events.single);

    expect(
      (style.family, style.size, style.isBold, style.isItalic, style.isUnderlined),
      ('My Font', 52, true, false, true),
    );
    expect(style.colors, [0x332211, 0x665544, 0xFF0000, 0x00FF00]);
    expect(style.clearness, [0x80, 0, 0, 0xFF]);
    expect((style.scaleX, style.scaleY, style.spacing, style.angle), (0.5, 2, 3, 10));
    expect((style.edge, style.outline, style.shadow), (StyledEdge.box, 1.5, 4));
    expect((style.alignment, style.marginLeft, style.marginRight, style.marginVertical), (9, 1, 2, 3));
    expect(style.isDirectionFree, isTrue);
  });

  group('Its colours', () {
    // Red, green, a brown wall, white and black, as files write them.
    const written = ['0000FF', '00FF00', '4060C0', 'FFFFFF', '000000'];
    const kept = [0xFF0000, 0x00FF00, 0xC06040, 0xFFFFFF, 0x000000];
    const changed = [0xFF1900, 0x00D700, 0xC9673D, 0xFFFFFF, 0x000000];
    for (final (name, info, isHd, expected) in [
      ('are turned into those of HD when they are meant for older video', 'YCbCr Matrix: TV.601', true, changed),
      ('are taken for older ones when nothing is said', 'Title: Signs', true, changed),
      ('stay as they are with older video', 'YCbCr Matrix: TV.601', false, kept),
      ('stay as they are when they are for HD', 'YCbCr Matrix: TV.709', true, kept),
      ('stay as they are when the file says so', 'YCbCr Matrix: None', true, kept),
    ]) {
      test(name, () {
        final file = readStyled(
          [for (final color in written) '{\\3c&H$color&}x'],
          info: info,
          styles: [for (final color in written) 'Style: $color,Arial,40,&H00$color'],
          isHd: isHd,
        );

        expect(written.map((name) => file.findStyle(name)!.colors.first), expected);
        expect(file.events.map((event) => StyledLine(event, file).lookAt(5000).pen.colors[2]), expected);
      });
    }
  });

  test('takes the last style of a name, and the usual one for a name that is not there', () {
    final sut = readStyled(
      [newEvent('a', style: 'Twice'), newEvent('b', style: 'Gone')],
      styles: ['Style: Default,A,1', 'Style: Twice,B,1', 'Style: Twice,C,1'],
    );

    expect(sut.events.map((event) => sut.styleOf(event).family), ['C', 'A']);
    expect(_read('[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,None,,0,0,0,,x').findStyle('Default'), isNull);
  });

  test('has its lines in the order of time, and those without any left out', () {
    final sut = readStyled([
      newEvent('second, with commas', start: '0:00:03.50', end: '0:01:00.00', layer: 3, margins: '10,20,30'),
      newEvent('first', start: '0:00:01.25', end: '1:00:00.00'),
      newEvent('gone', start: '0:00:05.00', end: '0:00:05.00'),
      newEvent(''),
      'Comment: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,said by nobody',
    ]);

    expect(sut.events.map((event) => event.text), ['first', 'second, with commas']);
    final StyledEvent(:start, :end, :layer, :order, :marginLeft, :marginRight, :marginVertical) = sut.events.last;
    expect((start, end, layer, order), (3500, 60000, 3, 0));
    expect((marginLeft, marginRight, marginVertical), (10, 20, 30));
  });

  // Lines are broken where they are too long together with these.
  test('keeps spaces before the words, and Japanese ones behind them', () {
    expect(readStyled(['  one \t ', '\u3000two\u3000 ']).events.map((event) => event.text), [
      '  one',
      '\u3000two\u3000',
    ]);
  });

  test('reads the older kind', () {
    final sut = _read('''
[Script Info]
ScriptType: v4.00
[V4 Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding
Style: *Default,Arial,20,65535,65535,0,8388608,-1,0,1,2,1,6,30,30,20,0,0
[Events]
Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: Marked=0,0:00:01.00,0:00:02.00,*Default,,0000,0000,0000,,Hello
''');

    final style = sut.styleOf(sut.events.single);

    expect((style.colors.first, style.colors[2], style.isBold, style.alignment), (0xFFFF00, 0x000080, true, 8));
    expect(sut.events.single.text, 'Hello');
  });

  test('is read with fields in an order of its own, and without any', () {
    const events = '[Events]\nFormat: Start, End, Text\nDialogue: 0:00:01.00,0:00:02.00,Hello, you';

    expect(_read(events).events.single.text, 'Hello, you');
    expect(_read('[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Hi').events.single.text, 'Hi');
  });

  test('knows all fonts that its lines ask for', () {
    final sut = readStyled(
      [r'{\fnOne Font\b1}a{\r Other}b', r'{\fn@Upright}c', r'{\rNo such style}d'],
      styles: ['Style: Default,Base,1', 'Style: Other,Second,1', 'Style: Unused,Third,1'],
    );

    expect(sut.families, {'base', 'one font', 'second', 'upright'});
  });

  test('hands out the fonts in it, whatever their letters look like', () {
    final font = Uint8List.fromList(List.generate(100, (index) => index * 37 % 256));
    String encode(List<int> bytes) {
      final bits = [
        for (final byte in bytes)
          for (var bit = 7; bit >= 0; bit--) byte >> bit & 1,
      ];
      final letters = StringBuffer();
      for (var at = 0; at < bits.length; at += 6) {
        var value = 0;
        for (var bit = 0; bit < 6; bit++) {
          value = value << 1 | (at + bit < bits.length ? bits[at + bit] : 0);
        }
        letters.writeCharCode(value + 33);
      }
      return letters.toString();
    }

    final letters = encode(font);
    final sut = _read('[Fonts]\nfontname: a_0.ttf\n${letters.substring(0, 80)}\n${letters.substring(80)}\n[Events]\n');

    expect(sut.fonts.single, font);
  });

  test('survives whatever else is in it', () {
    final whole = newStyled([
      r'{\an8\fad(100,200)\t(0,500,2,\fscx50\1c&HFF00&)\clip(1,2,3,4)}Up {\k50}and {\kf20}away\Nhome',
      r'{\p1\move(1,2,3,4,5,6)}m 0 0 l 100 0 100 100 b 1 2 3 4 5 6 s 1 2 3 4 5 6 7 8 c{\p0}',
      newEvent('Runs', effect: 'Banner;5;1;0'),
    ]);
    final random = Random(7);
    for (var round = 0; round < 400; round++) {
      final broken = Uint8List.fromList(round.isEven ? whole.sublist(0, random.nextInt(whole.length)) : whole);
      for (var i = 0; round > 100 && i < 20 && broken.isNotEmpty; i++) {
        broken[random.nextInt(broken.length)] = random.nextInt(256);
      }

      final sut = StyledFile.read(broken);

      for (final event in sut.events) {
        final line = StyledLine(event, sut);
        for (final moment in [event.start, event.start + 300, event.end - 1]) {
          line
            ..lookAt(moment)
            ..phaseAt(moment)
            ..changeAfter(moment);
        }
      }
    }
  });
}
