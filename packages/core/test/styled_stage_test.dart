import 'package:core/core.dart';
import 'package:test/test.dart';

import 'styled_file.dart';

const _second = 1000;

/// A font that goes one height above the foot of the letters and none below, of which each is half as wide.
const _style =
    'Style: Default,Test,40,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,0,0,2,40,40,30,1';

class _TestContext {
  _TestContext(
    List<String> events, {
    String info = 'PlayResX: 1280\nPlayResY: 720',
    String style = _style,
    ({int width, int height})? video,
  }) {
    sut = StyledStage(
      readStyled(events, info: info, styles: [style]),
      fonts: FontBook()..add(FontFace.readAll(newFont(reach: (1000, 0)))),
      video: video,
      measure: (letters) {
        measured.add(letters.text);
        return letters.text.length * (0.5 + letters.spacing);
      },
    );
  }

  late final StyledStage sut;
  final measured = <String>[];

  /// The words on screen from top to bottom, each with where it begins.
  List<(String, double, double)> places(int moment) => [
    for (final sprite in sut.at(moment))
      for (final segment in sprite.block.segments)
        (segment.letters?.text ?? 'shape', sprite.place.x + segment.left, sprite.place.y + sprite.shift + segment.foot),
  ];

  List<String> rows(int moment) => [for (final (text, _, _) in places(moment)) text];
}

void main() {
  group('Words stand', () {
    for (final (code, x, y) in [
      ('', 620.0, 690.0),
      (r'\an1', 40.0, 690.0),
      (r'\an3', 1200.0, 690.0),
      (r'\an5', 620.0, 380.0),
      (r'\an7', 40.0, 70.0),
      (r'\pos(100,200)', 80.0, 200.0),
      (r'\an7\pos(100,200)', 100.0, 240.0),
      (r'\an6\pos(100,200)', 60.0, 220.0),
      (r'\move(0,0,100,200,0,1000)\an7', 100.0, 240.0),
    ]) {
      test('at $x, $y with "$code"', () {
        expect(_TestContext(['{$code}ab']).places(5 * _second), [('ab', x, y)]);
      });
    }

    test('within the margins of their own line', () {
      final ctx = _TestContext([newEvent(r'{\an1}ab', margins: '100,0,50')]);

      expect(ctx.places(5 * _second), [('ab', 100.0, 670.0)]);
    });

    test('in the shape of the video, also when the file has another one', () {
      final ctx = _TestContext(
        [r'{\an7\pos(100,100)}ab'],
        info: 'PlayResX: 640\nPlayResY: 720',
        video: (width: 1920, height: 1080),
      );

      expect((ctx.sut.canvas.width, ctx.sut.canvas.height), (1280, 720));
      expect(ctx.places(5 * _second), [('ab', 200.0, 140.0)]);
    });
  });

  group('Long lines', () {
    // Five words of ten letters fit side by side.
    final long = [for (var i = 0; i < 6; i++) 'abcdefg${i}ij'].join(' ');

    for (final (name, code, lengths) in [
      ('are broken into even ones', '', [32, 32]),
      ('are filled first when the file says so', r'{\q1}', [54, 10]),
    ]) {
      test(name, () => expect(_TestContext(['$code$long']).rows(5 * _second).map((row) => row.length), lengths));
    }

    test('are broken only where the file says so when it says that', () {
      expect(_TestContext(['{\\q2}$long']).rows(5 * _second), [long]);
      expect(_TestContext([r'{\q2}a\nb\Nc']).rows(5 * _second), ['a', 'b', 'c']);
    });

    test('are never broken within a word', () {
      expect(_TestContext(['a' * 100]).rows(5 * _second), ['a' * 100]);
    });

    test('have no spaces at their ends', () {
      expect(_TestContext([r'  one  \N  two  ']).rows(5 * _second), ['one', 'two']);
    });

    test('are half as high when there is nothing in them', () {
      expect(_TestContext([r'{\an7}a\N\Nb']).places(5 * _second).map((place) => place.$3), [70, 130]);
    });
  });

  test('Words that look different stand one after the other', () {
    expect(_TestContext([r'{\an1}ab{\b1}cd{\p1}m 0 0 l 50 0 50 50 0 50{\p0}ef']).places(5 * _second), [
      ('ab', 40.0, 690.0),
      ('cd', 80.0, 690.0),
      ('shape', 120.0, 690.0),
      ('ef', 170.0, 690.0),
    ]);
  });

  test('Japanese stands upright in a font for text from top to bottom, one height from letter to letter', () {
    final ctx = _TestContext(['{\\an1\\fn@Test}ab\u6F22\u5B57{\\fsp10}\u6F22\u5B57{\\fnTest\\fsp0}\u6F22c']);

    expect(ctx.places(5 * _second), [
      ('ab', 40.0, 690.0),
      ('\u6F22\u5B57', 80.0, 690.0),
      ('\u6F22\u5B57', 160.0, 690.0),
      ('\u6F22c', 260.0, 690.0),
    ]);
    expect(
      [for (final segment in ctx.sut.at(5 * _second).single.block.segments) segment.letters!.isUpright],
      [false, true, true, false],
    );
  });

  group('Hebrew', () {
    final free = '${_style.substring(0, _style.length - 1)}-1';

    test('begins on the right', () {
      final ctx = _TestContext(['{\\an1}\u05D0\u05D1{\\b1}\u05D2\u05D3'], style: free);

      expect(ctx.places(5 * _second), [('\u05D2\u05D3', 40.0, 690.0), ('\u05D0\u05D1', 80.0, 690.0)]);
    });

    for (final (name, style, rows) in [
      ('goes the other way within a line that does not', free, ['ab', '\u05D1', '\u05D0', 'cd']),
      ('stays in the order it is written when nobody asked', _style, ['ab', '\u05D0', '\u05D1', 'cd']),
    ]) {
      test(name, () {
        final ctx = _TestContext(['ab{\\b1}\u05D0{\\b0}\u05D1{\\b1}cd'], style: style);

        expect(ctx.rows(5 * _second), rows);
      });
    }
  });

  group('Lines that come together', () {
    test('move out of the way of each other', () {
      final ctx = _TestContext(['first', 'second', r'{\an8}third', r'{\an8}fourth']);

      expect(ctx.places(5 * _second).map((place) => (place.$1, place.$3)), [
        ('first', 690.0),
        ('second', 650.0),
        ('third', 70.0),
        ('fourth', 110.0),
      ]);
    });

    test('keep their place when the one below goes', () {
      final ctx = _TestContext([
        newEvent('first', end: '0:00:03.00'),
        newEvent('second', start: '0:00:02.00'),
        newEvent('third', start: '0:00:04.00'),
      ]);

      expect([1, 2, 3, 4].map((second) => ctx.places(second * _second).map((place) => (place.$1, place.$3))), [
        [('first', 690.0)],
        [('first', 690.0), ('second', 650.0)],
        [('second', 650.0)],
        [('second', 650.0), ('third', 690.0)],
      ]);
    });

    test('do not mind signs, nor those of another layer', () {
      final ctx = _TestContext(['first', r'{\pos(640,690)}sign', newEvent('above', layer: 1)]);

      expect(ctx.places(5 * _second).map((place) => place.$3), [690, 690, 690]);
    });
  });

  test('What is at the back comes first', () {
    final ctx = _TestContext([newEvent('front', layer: 5), newEvent('back'), newEvent('middle', layer: 2)]);

    expect(ctx.rows(5 * _second), ['back', 'middle', 'front']);
  });

  group('Time', () {
    test('brings lines and takes them away', () {
      final ctx = _TestContext([
        newEvent('one', end: '0:00:03.00'),
        newEvent('two', start: '0:00:03.00', end: '0:00:05.00'),
      ]);

      expect([0, 1000, 2999, 3000, 5000].map(ctx.rows), [
        isEmpty,
        ['one'],
        ['one'],
        ['two'],
        isEmpty,
      ]);
      expect([0, 1000, 2999, 3000, 5000].map(ctx.sut.changeAfter), [1000, 3000, 3000, 5000, null]);
    });

    test('may go back', () {
      final ctx = _TestContext([newEvent('one', end: '0:00:03.00'), newEvent('two', start: '0:00:03.00')]);
      ctx.rows(4000);

      expect(ctx.rows(2000), ['one']);
      expect(ctx.rows(4000), ['two']);
    });

    test('tells for how long a line looks the same, wherever it goes', () {
      for (final (code, moment, lasting) in [
        ('', 2000, 9000),
        (r'{\move(0,0,9,9)\fad(500,500)}', 2000, 9000),
        (r'{\t(3000,4000,\frz90)}', 2000, 2000),
        (r'{\t(3000,4000,\frz90)}', 4500, 0),
        (r'{\t(3000,4000,\frz90)}', 6000, 5000),
      ]) {
        expect(_TestContext(['${code}ab']).sut.at(moment).single.lasting, lasting);
      }
    });

    test('does not have the same words measured again', () {
      final ctx = _TestContext([r'{\move(0,0,100,0)}Hello']);
      final first = ctx.sut.at(2000).single;
      final second = ctx.sut.at(3000).single;

      expect(ctx.measured, ['Hello']);
      expect((second.block == first.block, second.place.x - first.place.x), (true, 10));
    });

    test('has them measured again when fonts have come', () {
      final ctx = _TestContext(['Hello'])..rows(2000);

      ctx.sut.setAgain();
      ctx.rows(2000);

      expect(ctx.measured, ['Hello', 'Hello']);
    });
  });

  group('When there is too much', () {
    List<String> repeat(String text, int count) => List.filled(count, text);

    const glow = r'{\pos(1,1)\blur5}x';
    for (final (name, event, count, isOnce, detail) in [
      ('a few glows are drawn', glow, 40, false, StyledDetail.full),
      ('glows go first', glow, 100, false, StyledDetail.noGlow),
      ('glows stay when they are drawn only once', glow, 200, true, StyledDetail.full),
      ('shadows go next', r'{\pos(1,1)\bord1\shad1}x', 200, false, StyledDetail.plain),
      ('shapes go last', '{\\pos(1,1)\\p1}m 0 0 ${'l 1 1 ' * 100}', 200, false, StyledDetail.words),
    ]) {
      test(name, () {
        final ctx = _TestContext(repeat(event, count));
        final sprites = ctx.sut.at(5000);

        ctx.sut.shareWork(once: isOnce ? sprites : [], always: isOnce ? [] : sprites);

        expect(sprites.map((sprite) => sprite.detail).toSet(), {detail});
      });
    }

    test('lines that have been drawn stay as they are when others come', () {
      final ctx = _TestContext([
        ...repeat(glow, 40),
        for (var i = 0; i < 100; i++) newEvent(glow, start: '0:00:06.00', end: '0:00:07.00'),
      ]);
      final first = ctx.sut.at(5000);
      ctx.sut.shareWork(always: first);

      final others = ctx.sut.at(6000).where((sprite) => !first.contains(sprite)).toList();
      ctx.sut.shareWork(always: others);

      expect(others.map((sprite) => sprite.detail).toSet(), {StyledDetail.noGlow});
      expect(first.map((sprite) => sprite.detail).toSet(), {StyledDetail.full});
    });

    test('what is at the back is left out', () {
      final ctx = _TestContext([...repeat('back', 5000), newEvent('front', layer: 1)]);

      final rows = ctx.rows(5000);

      expect((rows.length, rows.last), (1000, 'front'));
    });

    test('more is left out of what is gone at once', () {
      final ctx = _TestContext(repeat(newEvent('back', start: '0:00:05.00', end: '0:00:05.04'), 5000));

      expect(ctx.rows(5000), hasLength(250));
    });

    test('signs are left out before what is said, however far back that is', () {
      final signs = [
        for (var i = 0; i < 1200; i++)
          newEvent('{\\pos(1,1)}sign', layer: 5, end: i < 1000 ? '0:00:06.00' : '0:00:11.00'),
      ];
      final ctx = _TestContext([newEvent('said'), ...signs]);

      expect((ctx.rows(5000).length, ctx.rows(5000).first), (1000, 'said'));
      expect(ctx.rows(7000), hasLength(201));
    });

    test('less is drawn while the device does not keep up, and no more before it does', () {
      const turning = r'{\t(\frz90)\blur5}x';
      final ctx = _TestContext([...repeat(turning, 25), ...repeat(newEvent(turning, end: '0:00:06.00'), 25)]);
      StyledDetail draw(int moment) {
        final sprites = ctx.sut.at(moment);
        ctx.sut.shareWork(always: sprites);
        return sprites.first.detail;
      }

      expect(draw(5000), StyledDetail.full);

      expect(ctx.sut.easeOff(), isTrue);
      expect(draw(5033), StyledDetail.noGlow);
      expect(draw(7000), StyledDetail.noGlow);

      ctx.sut.recover();
      expect(draw(7033), StyledDetail.full);
    });

    for (final (name, event, count, eased) in [
      (
        'drawing less saves something until only words and their edges are left',
        r'{\t(\frz90)\blur5\bord1\shad1}x',
        40,
        [true, true, false, false, false],
      ),
      ('drawing less saves nothing of a single glow', r'{\t(\frz90)\blur5}x', 1, List.filled(5, false)),
      ('drawing less saves nothing of words alone', r'{\t(\frz90)}x', 500, List.filled(5, false)),
    ]) {
      test(name, () {
        final ctx = _TestContext(repeat(event, count));
        bool easeOff(int moment) {
          ctx.sut.shareWork(always: ctx.sut.at(moment));
          return ctx.sut.easeOff();
        }

        expect([for (var i = 0; i < 5; i++) easeOff(5000 + i * 33)], eased);
      });
    }

    test('a file with a hundred thousand lines is gone through in time', () {
      final ctx = _TestContext([
        for (var i = 0; i < 100000; i++) newEvent('{\\pos($i,$i)}a', start: '0:00:0${i % 9}.00', end: '0:00:09.00'),
      ]);
      final watch = Stopwatch()..start();

      for (var moment = 0; moment < 9000; moment += 500) {
        ctx.sut.at(moment);
      }

      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });
  });
}
