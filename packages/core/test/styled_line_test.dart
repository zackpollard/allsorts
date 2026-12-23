import 'package:core/core.dart';
import 'package:test/test.dart';

import 'styled_file.dart';

/// All lines of these tests come at one second and go at eleven.
const _start = 1000;

StyledLook _look(String text, {int at = 0}) => readLine(text).lookAt(_start + at);

StyledPen _pen(String text, {int at = 0}) => _look(text, at: at).runs.last.pen;

void main() {
  group('A code', () {
    final cases = <String, (Object? Function(StyledPen pen), Object?)>{
      r'\b1': ((pen) => pen.weight, 700),
      r'\b0': ((pen) => pen.weight, 400),
      r'\b900': ((pen) => pen.weight, 900),
      r'\b1\b': ((pen) => pen.weight, 400),
      r'\i1': ((pen) => pen.isItalic, true),
      r'\i1\i7': ((pen) => pen.isItalic, false),
      r'\u1': ((pen) => pen.isUnderlined, true),
      r'\s1': ((pen) => pen.isStruckOut, true),
      r'\fnOther Font': ((pen) => pen.family, 'Other Font'),
      r'\fnOther\fn': ((pen) => pen.family, 'Arial'),
      r'\fs60': ((pen) => pen.size, 60),
      r'\fs+5': ((pen) => pen.size, 60),
      r'\fs-5': ((pen) => pen.size, 20),
      r'\fs-50': ((pen) => pen.size, 40),
      r'\fs0': ((pen) => pen.size, 40),
      r'\fscx50\fscy150': ((pen) => (pen.scaleX, pen.scaleY), (0.5, 1.5)),
      r'\fscx50\fscy150\fsc': ((pen) => (pen.scaleX, pen.scaleY), (1, 1)),
      r'\fsp-3': ((pen) => pen.spacing, -3),
      r'\frx10\fry20\frz30': ((pen) => (pen.angleX, pen.angleY, pen.angleZ), (10, 20, 30)),
      r'\fr45': ((pen) => pen.angleZ, 45),
      r'\fax-0.2\fay.5': ((pen) => (pen.leanX, pen.leanY), (-0.2, 0.5)),
      r'\bord3': ((pen) => (pen.edgeX, pen.edgeY), (3, 3)),
      r'\xbord3\ybord4': ((pen) => (pen.edgeX, pen.edgeY), (3, 4)),
      r'\bord-3': ((pen) => pen.edgeX, 0),
      r'\shad3': ((pen) => (pen.shadowX, pen.shadowY), (3, 3)),
      r'\xshad-3\yshad4': ((pen) => (pen.shadowX, pen.shadowY), (-3, 4)),
      r'\be3': ((pen) => pen.softness, 3),
      r'\blur2.5': ((pen) => pen.blur, 2.5),
      r'\blur99999': ((pen) => pen.blur, 100),
      r'\c&H0000FF&': ((pen) => pen.colors.first, 0xFF0000),
      r'\1c&HFF0000&': ((pen) => pen.colors.first, 0x0000FF),
      r'\2c&HFF&\3c&HFF00&\4c&H112233': ((pen) => pen.colors.sublist(1), [0xFF0000, 0x00FF00, 0x332211]),
      r'\3cHFF00&': ((pen) => pen.colors[2], 0x00FF00),
      r'\c&HFF&\c': ((pen) => pen.colors.first, 0xFFFFFF),
      r'\alpha&H40&': ((pen) => pen.clearness, [0x40, 0x40, 0x40, 0x40]),
      r'\1a&H10&\2a&H20&\3a&H30&\4a&H40&': ((pen) => pen.clearness, [0x10, 0x20, 0x30, 0x40]),
      r'\fs(60)': ((pen) => pen.size, 60),
      r'\ fs 60 ': ((pen) => pen.size, 60),
      r'\fs60\r': ((pen) => pen.size, 40),
      r'\rNo such style\b1': ((pen) => (pen.size, pen.weight), (40, 700)),
      r'\what\fs60\xyz': ((pen) => pen.size, 60),
      r'anything \fs60 at all': ((pen) => pen.size, 60),
    };
    for (final MapEntry(key: code, value: (read, expected)) in cases.entries) {
      test('$code is followed', () => expect(read(_pen('{$code}x')), expected));
    }

    test('takes on another style, and then goes back to that', () {
      final file = readStyled([r'{\rBig}a{\fs3\fs}b{\r}c'], styles: ['Style: Default,A,40', 'Style: Big,B,90']);

      final look = StyledLine(file.events.single, file).lookAt(_start);

      expect(look.runs.map((run) => (run.text, run.pen.family, run.pen.size)), [('ab', 'B', 90), ('c', 'A', 40)]);
    });
  });

  group('What is read', () {
    for (final (text, words) in [
      (r'one\Ntwo\nthree\hfour', 'one\ntwo three\u00a0four'),
      (r'{\q2}one\ntwo', 'one\ntwo'),
      (r'a{comment}b{\pos(1,2)}c', 'abc'),
      (r'a \{b\} c', 'a {b} c'),
      (r'a{\fs20', 'a'),
      ('a{b', 'a{b'),
      (r'a{b{\fs20', 'a{b'),
      (r'a\b', r'a\b'),
      (r'{\p1}m 0 0 l 1 1{\p0}after', 'after'),
      ('{}', ''),
    ]) {
      test('of $text is "$words"', () => expect(_look(text).runs.map((run) => run.text).join(), words));
    }
  });

  test('Shapes come in finer dots the higher their number', () {
    final [first, second] = _look(r'{\p1}m 0 0{\p3\pbo-7}l 1 1').runs;

    expect(first.shape, (commands: 'm 0 0', scale: 1.0, lift: 0.0));
    expect(second.shape, (commands: 'l 1 1', scale: 0.25, lift: -7.0));
  });

  group('The place', () {
    for (final (code, alignment) in [
      ('', 2),
      (r'\an7', 7),
      (r'\an0', 2),
      (r'\an7\an3', 7),
      (r'\a1', 1),
      (r'\a5', 7),
      (r'\a6', 8),
      (r'\a10', 5),
      (r'\a4', 7),
    ]) {
      test('is at $alignment with "$code"', () => expect(_look('{$code}x').alignment, alignment));
    }

    test('is the first one that is named', () {
      final sut = readLine(r'{\pos(10,20)\pos(30,40)\org(5,6)\org(7,8)}x');

      final look = sut.lookAt(_start);

      expect((look.place, look.origin), ((x: 10.0, y: 20.0), (x: 5.0, y: 6.0)));
      expect((sut.isPlaced, sut.isYielding), (true, false));
    });

    test('is not taken from a code with too few values', () => expect(_look(r'{\pos(10)}x').place, isNull));

    test('belongs to a line that is told nothing about it', () {
      final sut = readLine(r'{\an8\fs20\fad(1,1)}x');

      expect((sut.isPlaced, sut.isYielding), (false, true));
    });

    for (final (moment, x) in [(0, 0.0), (2000, 0.0), (3000, 50.0), (4000, 100.0), (9000, 100.0)]) {
      test('has moved to $x after $moment ms', () {
        expect(_look(r'{\move(0,0,100,200,2000,4000)}x', at: moment).place, (x: x, y: x * 2));
      });
    }

    test('moves for as long as the line is there when no times are said', () {
      expect(_look(r'{\move(0,0,100,200)}x', at: 5000).place, (x: 50.0, y: 100.0));
    });
  });

  group('Fading', () {
    for (final (code, moment, fade) in [
      (r'\fad(1000,2000)', 0, 255),
      (r'\fad(1000,2000)', 500, 127),
      (r'\fad(1000,2000)', 5000, 0),
      (r'\fad(1000,2000)', 9000, 127),
      (r'\fade(255,32,224,0,1000,2000,3000)', 1500, 32),
      (r'\fade(255,32,224,0,1000,2000,3000)', 2500, 128),
      (r'\fade(255,32,224,0,1000,2000,3000)', 9000, 224),
    ]) {
      test('$code is at $fade after $moment ms', () => expect(_look('{$code}x', at: moment).fade, fade));
    }
  });

  group('A change', () {
    for (final (code, moment, size) in [
      (r'\t(\fs80)', 5000, 60.0),
      (r'\t(0,1000,\fs80)', 500, 60.0),
      (r'\t(0,1000,\fs80)', 1000, 80.0),
      (r'\t(1000,2000,\fs80)', 500, 40.0),
      (r'\t(0,1000,2,\fs80)', 500, 50.0),
      (r'\t(2,\fs80)', 5000, 50.0),
      (r'\t(-9999,\fs80)', 5000, 80.0),
      (r'\t(0,1000,\fs80)\t(1000,2000,\fs40)', 1500, 60.0),
      (r'\t(0,1000,\fs80\t(0,1000,\fs10))', 1000, 80.0),
      (r'\t(0,1000,\fs80', 500, 60.0),
      (r'\t(0,1000)', 500, 40.0),
    ]) {
      test('$code is at $size after $moment ms', () => expect(_pen('{$code}x', at: moment).size, size));
    }

    test('goes from one colour to the other', () {
      expect(_pen(r'{\t(0,1000,\c&H000000&\1a&HFF&)}x', at: 500).colors.first, 0x808080);
      expect(_pen(r'{\t(0,1000,\c&H000000&\1a&HFF&)}x', at: 500).clearness.first, 128);
    });

    test('moves what cuts the line', () {
      final look = _look(r'{\clip(0,0,100,100)\t(0,1000,\clip(100,100,200,200))}x', at: 500);

      expect(look.window, (left: 50.0, top: 50.0, right: 150.0, bottom: 150.0));
      expect(look.isWindowInverted, isFalse);
    });
  });

  test('A line is cut by a shape, or by what is outside of it', () {
    final look = _look(r'{\iclip(2,m 0 0 l 10 0 10 10)}x');

    expect(look.stencil, (commands: 'm 0 0 l 10 0 10 10', scale: 0.5, lift: 0.0));
    expect(look.isStencilInverted, isTrue);
  });

  group('A song', () {
    List<double> sing(String text, int at) => [for (final run in _look(text, at: at).runs) run.sung];

    test('changes one piece after the other', () {
      const text = r'{\k100}one {\kf100}two {\ko100}three';

      expect(_look(text).runs.map((run) => run.karaoke), [Karaoke.switched, Karaoke.swept, Karaoke.edged]);
      expect(sing(text, 0), [1, 0, 0]);
      expect(sing(text, 1500), [1, 0.5, 0]);
      expect(sing(text, 2000), [1, 1, 1]);
    });

    test('starts where it is told', () => expect(sing(r'{\kt300\k10}one', 2999), [0]));

    test('keeps waiting for the rest when the look changes in the middle', () {
      expect(sing(r'{\kf100}on{\b1}e', 500), [0.5, 0]);
    });
  });

  group('A line that runs by itself', () {
    for (final (effect, scroll) in [
      ('Banner;20', (direction: StyledScrolling.left, shift: 50.0, top: 0.0, bottom: 0.0)),
      ('Banner;20;1;0', (direction: StyledScrolling.right, shift: 50.0, top: 0.0, bottom: 0.0)),
      ('Scroll up;400;100;20', (direction: StyledScrolling.up, shift: 50.0, top: 100.0, bottom: 400.0)),
      ('Scroll down;100;400;0', (direction: StyledScrolling.down, shift: 1000.0, top: 100.0, bottom: 400.0)),
      ('Banner', null),
      ('Karaoke', null),
    ]) {
      test('goes by "$effect"', () => expect(readLine('x', effect: effect).lookAt(_start + 1000).scroll, scroll));
    }
  });

  group('What is drawn again', () {
    test('is nothing while a line stays as it is', () {
      final sut = readLine('Hello');

      expect((sut.isMovingAt(5000), sut.changeAfter(5000)), (false, null));
    });

    test('is a line that moves, only as long as it does', () {
      final sut = readLine(r'{\move(0,0,9,9,1000,2000)}x');

      expect([1500, 2500, 3500].map(sut.isMovingAt), [false, true, false]);
      expect([1500, 2500, 3500].map(sut.isChangingAt), [false, false, false]);
      expect([1500, 2500, 3500].map(sut.changeAfter), [2000, 3000, null]);
    });

    test('is a song when what waited for its end changes', () {
      expect(readLine(r'{\k100}on{\b1}e').changeAfter(1500), 2000);
    });

    test('is a song when the next piece comes', () {
      final sut = readLine(r'{\k100}one {\k100}two');

      expect(sut.isMovingAt(1500), isFalse);
      expect(sut.changeAfter(1500), 2000);
      expect(sut.phaseAt(1500), isNot(sut.phaseAt(2000)));
    });
  });

  test('Lines that are far too long are cut', () {
    expect(_look('{' * 200000).runs.single.text, hasLength(4000));
    expect(_look('word ' * 5000).runs.single.text, hasLength(4000));
    expect(_look('${r'{\fs10}' * 5000}{\\fs90}x').runs.single.pen.size, 10);
  });
}
