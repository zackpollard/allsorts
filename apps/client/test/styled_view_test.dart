import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;
import 'dart:ui' show FrameTiming;

import 'package:client/screens/player/styled_letters.dart';
import 'package:client/screens/player/styled_sheet.dart';
import 'package:client/screens/player/styled_view.dart';
import 'package:core/core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/core/test/styled_file.dart';
import 'harness.dart';

const _screen = Rect.fromLTWH(0, 0, 1280, 720);

/// A white block, 100 wide and high.
const _block = r'{\bord0\shad0\p1}m 0 0 l 100 0 100 100 0 100';

/// What can be seen of subtitles: where it is and what colour the middle of it has.
typedef _Ink = ({Rect place, Color middle});

class _Drawing {
  _Drawing(List<String> events, {FontBook? fonts, ({int width, int height})? video}) {
    stage = StyledStage(readStyled(events), fonts: fonts ?? FontBook(), measure: scribe.measure, video: video);
    sheet = StyledSheet(stage, scribe);
    addTearDown(sheet.dispose);
  }

  final scribe = StyledScribe(const TextStyle(fontFamily: 'Figtree', fontFamilyFallback: ['MaterialIcons']));
  late final StyledStage stage;
  late final StyledSheet sheet;

  Future<_Ink?> draw(int moment, {Rect video = _screen, Rect free = _screen, double pixelRatio = 1}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);
    (sheet..show(stage.at(moment))).paint(canvas, video: video, free: free, pixelRatio: pixelRatio);
    final (width, height) = ((_screen.width * pixelRatio).round(), (_screen.height * pixelRatio).round());
    final image = await recorder.endRecording().toImage(width, height);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    Rect? all;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (bytes.getUint8((y * width + x) * 4 + 3) > 20) {
          final dot = Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1);
          all = all?.expandToInclude(dot) ?? dot;
        }
      }
    }
    if (all == null) {
      return null;
    }

    final at = (all.center.dy.floor() * width + all.center.dx.floor()) * 4;
    final [red, green, blue, cover] = [for (var part = 0; part < 4; part++) bytes.getUint8(at + part)];
    return (
      place: Rect.fromLTRB(
        all.left / pixelRatio,
        all.top / pixelRatio,
        all.right / pixelRatio,
        all.bottom / pixelRatio,
      ),
      middle: Color.fromARGB(cover, red, green, blue),
    );
  }
}

class _Notes implements Logger {
  final notes = <String>[];

  @override
  void debug(String message) => notes.add(message);

  @override
  void error(String message, [Object? error, StackTrace? stack]) {}
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await TestContext.loadRealText();
  });

  group('Drawing', () {
    const middle = Rect.fromLTWH(300, 200, 100, 100);
    const place = r'{\an7\pos(300,200)}';

    for (final (name, code, expected, color) in [
      ('a shape', '', middle, 0xFFFFFFFF),
      ('a colour', r'{\c&H0000FF&}', middle, 0xFFFF0000),
      ('what is half clear', r'{\1a&H80&}', middle, 0x7FFFFFFF),
      ('what has half faded', r'{\fade(128,128,128,0,0,0,0)}', middle, 0x7FFFFFFF),
      ('an edge', r'{\bord10}', middle.inflate(10), 0xFFFFFFFF),
      ('an edge that is wider than high', r'{\xbord20}', const Rect.fromLTRB(280, 200, 420, 300), 0xFFFFFFFF),
      ('an edge alone', r'{\bord10\1a&HFF&}', middle.inflate(10), 0x00000000),
      ('a shadow', r'{\xshad20\yshad10}', const Rect.fromLTRB(300, 200, 420, 310), 0xFFFFFFFF),
      ('what is stretched', r'{\fscx200\fscy50}', const Rect.fromLTWH(300, 200, 200, 50), 0xFFFFFFFF),
      ('what is turned', r'{\frz90}', const Rect.fromLTWH(300, 100, 100, 100), 0xFFFFFFFF),
      ('what is cut off', r'{\clip(0,0,340,720)}', const Rect.fromLTRB(300, 200, 340, 300), 0xFFFFFFFF),
      ('what is cut out', r'{\iclip(0,0,340,720)}', const Rect.fromLTRB(340, 200, 400, 300), 0xFFFFFFFF),
      (
        'what is cut by a shape',
        r'{\clip(m 0 0 l 320 0 320 720 0 720)}',
        const Rect.fromLTRB(300, 200, 320, 300),
        0xFFFFFFFF,
      ),
    ]) {
      test('shows $name', () async {
        final ink = await _Drawing([place + _block.replaceFirst('}', '}$code')]).draw(5000);

        expect(ink?.place, within(distance: 1.5, from: expected));
        expect(ink?.middle, within(distance: 0.02, from: Color(color)));
      });
    }

    test('shows a glow around the edge', () async {
      final ink = await _Drawing([place + _block.replaceFirst('}', r'}{\blur8}')]).draw(5000);

      expect(ink!.place.width, inExclusiveRange(110, 200));
    });

    test('shows nothing of what is gone, behind the eye or larger than anything', () async {
      for (final code in [
        ...[r'{\fade(255,255,255,0,0,0,0)}', r'{\frx90}', r'{\org(300,-90000)\frx60}'],
        ...[r'{\fscx300000}', r'{\bord1e9\frx80}', r'{\fax1e9\fry4}', r'{\fay1e9}', r'{\fscy0.001\fax4}'],
      ]) {
        expect(await _Drawing([place + _block.replaceFirst('}', '}$code')]).draw(5000), isNull);
      }
    });

    test('shows what is in front of the eye of something that ends behind it', () async {
      final ink = await _Drawing([
        r'{\an7\pos(300,200)\org(350,20)\frx60\fscy220\bord0\shad0\p1}m 0 0 l 100 0 100 100 0 100',
      ]).draw(5000);

      expect(ink?.place, within(distance: 3, from: const Rect.fromLTRB(105, 200, 595, 720)));
    });

    test('shows the letters in front of the eye of words that end behind it', () async {
      Future<Rect> write(String text) async => (await _Drawing([
        '{\\q2\\an4\\pos(300,360)\\org(300,360)\\fry-60\\fs60\\fsp8\\bord2\\shad0}$text',
      ]).draw(5000))!.place;

      final short = await write('Hill');

      final long = await write('Hill and valley, as far as one can see and further');
      final apart = await write('Hill${'\u00a0' * 60}and valley');

      expect(long.left, within(distance: 1, from: short.left));
      expect(long.right, _screen.right);
      expect(apart, within(distance: 1, from: short));
    });

    test('shows what is left of words that end behind the eye where it was', () async {
      Future<Rect> write(int angle, String text) async => (await _Drawing([
        '{\\q2\\an4\\pos(300,360)\\org(300,360)\\fry-$angle\\fs60\\bord0\\shad0}$text',
      ]).draw(5000))!.place;
      const words = 'Hill and valley, as far as one can see and further';
      // Its font has its foot farther down.
      const symbol = '\ue000';
      const hebrew = '\u05D0\u05D1\u05D2 \u05D3\u05D4\u05D5 \u05D6\u05D7\u05D8 \u05D9\u05DB\u05DC \u05DE\u05E0\u05E1';

      final plain = await write(60, words);
      final mixed = await write(60, '$words $symbol');

      expect(mixed, within(distance: 1, from: plain));
      for (final angle in [48, 50, 52, 60, 74]) {
        expect((await write(angle, hebrew)).left, inInclusiveRange(300, 306), reason: 'at $angle degrees');
      }
    });

    for (final (name, angle, isItalic, right) in [
      ('shows all letters that are in front of the eye, however large and close they are', 70, false, 1185.0),
      ('leaves out one so close to the eye that a part of it may be behind it', 80, false, 685.0),
      ('leaves out one of a font that leans sooner, as those reach farther', 70, true, 725.0),
    ]) {
      test(name, () async {
        final face = FontFace.readAll(newFont(family: 'Arial', isItalic: isItalic, reach: (905, 212))).single;

        final ink = await _Drawing([
          '{\\an5\\pos(640,360)\\fry-$angle\\fs200\\bord0\\shad0}HELLO',
        ], fonts: FontBook()..add([face])).draw(5000);

        expect(ink!.place.right, within(distance: 10, from: right));
      });
    }

    for (final (name, code) in [
      ('wide', r'\bord6'),
      ('wider than high', r'\xbord16\ybord1'),
      ('around bold and leaning words', r'\bord2\i1\b1'),
    ]) {
      test('shows letters near the eye together with their edge or not at all, when that is $name', () async {
        for (var angle = 60; angle < 85; angle++) {
          Future<Rect> write(String clear) async => (await _Drawing([
            '{\\an5\\pos(640,360)\\fry-$angle\\fs105\\shad0$code$clear}HELLO THERE',
          ]).draw(5000))!.place;

          final (whole, letters) = (await write(''), await write(r'\3a&HFF&'));

          final (above, beside) = (letters.top - whole.top, whole.right - letters.right);
          expect(above, greaterThan(2), reason: 'at $angle degrees');
          expect(beside, letters.right == _screen.right ? 0 : inExclusiveRange(2, 150), reason: 'at $angle degrees');
        }
      });
    }

    test('shows bold and leaning words also when their font is missing', () async {
      Future<Rect> write(String code) async => (await _Drawing(['{\\an7\\pos(300,200)$code}Hill']).draw(5000))!.place;

      final plain = await write('');

      expect((await write(r'\b1')).width, greaterThan(plain.width + 2));
      expect((await write(r'\i1')).width, greaterThan(plain.width + 5));
    });

    test('shows letters that the font does not have as bold as the others', () async {
      Future<Rect> write(int weight) async {
        final face = FontFace.readAll(newFont(family: 'Arial', weight: weight, isBold: weight > 400)).single;
        return (await _Drawing([r'{\an7\pos(300,200)}Hill'], fonts: FontBook()..add([face])).draw(5000))!.place;
      }

      expect((await write(700)).width, greaterThan((await write(400)).width + 2));
    });

    test('shows letters upright in a font for text from top to bottom', () async {
      Future<Rect> write(String font) async =>
          (await _Drawing(['{\\an7\\pos(300,200)\\bord0\\shad0\\fs100\\fn$font}\u2014']).draw(5000))!.place;

      final (lying, upright) = (await write('None'), await write('@None'));

      expect(upright.size, within(distance: 1.5, from: lying.size.flipped));
      // In the middle of its place, which is as wide as it is high.
      expect(upright.center.dx, inInclusiveRange(330, 360));
    });

    test('shows words that are read from the right, with their spaces', () async {
      _Drawing write(String text) => _Drawing(['{\\fe-1\\an7\\pos(300,200)}$text']);

      final whole = await write('\u05D0\u05D0 \u05D0').draw(5000);
      final pieces = await write('\u05D0\u05D0 {\\c&HFEFEFE&}\u05D0').draw(5000);

      expect(whole!.place.left, inInclusiveRange(290, 310));
      expect(pieces!.place, within(distance: 2, from: whole.place));
    });

    test('keeps a picture that only moves, and draws it where it is now', () async {
      final sut = _Drawing(['{\\an7\\move(0,0,1000,500,0,10000)}$_block']);

      for (final (moment, left) in [(2000, 100.0), (3000, 200.0), (4000, 300.0), (6000, 500.0)]) {
        final ink = await sut.draw(moment);

        expect(ink?.place.topLeft, within(distance: 1, from: Offset(left, left / 2)));
      }
    });

    test('keeps glows while many lines stand still beside one that moves', () async {
      final sut = _Drawing([
        '$place{\\blur8}$_block',
        for (var i = 0; i < 80; i++) newEvent('$place{\\blur8}$_block', layer: -1),
        '{\\an7\\move(300,200,310,210)\\1a&HFF&}$_block',
      ]);

      for (final moment in [2000, 2033, 2066]) {
        expect((await sut.draw(moment))!.place.width, inExclusiveRange(110, 200));
      }
    });

    test('shows all of what waits beside the screen once it moves in', () async {
      final sut = _Drawing(['{\\an7\\move(-60,200,300,200,5000,6000)}$_block']);

      expect((await sut.draw(4000))?.place, within(distance: 1, from: const Rect.fromLTRB(0, 200, 40, 300)));
      expect((await sut.draw(8000))?.place, within(distance: 1, from: middle));
    });

    /// How large the pictures are that are made of lines, one after the other.
    List<int> watchPictures(_Drawing sut, Iterable<int> moments) {
      final sizes = <int>[];
      ui.Image.onCreate = (image) => sizes.add(image.width * image.height);
      addTearDown(() => ui.Image.onCreate = null);
      for (final moment in moments) {
        final recorder = ui.PictureRecorder();
        sut.sheet
          ..show(sut.stage.at(moment))
          ..paint(Canvas(recorder), video: _screen, free: _screen, pixelRatio: 1);
        recorder.endRecording().dispose();
      }
      ui.Image.onCreate = null;
      return sizes;
    }

    test('keeps no more of a line than its window shows, such as a strip of many', () async {
      final sut = _Drawing([
        for (var i = 0; i < 50; i++) '$place{\\clip(0,${200 + i * 2},1280,${202 + i * 2})}$_block',
      ]);

      final sizes = watchPictures(sut, [5000]);

      expect(sizes, hasLength(50));
      expect(sizes, everyElement(lessThan(100 * 6)));
      expect((await sut.draw(5000))?.place, within(distance: 1, from: middle));
    });

    test('draws a line once while it moves and fades', () {
      final sut = _Drawing([r'{\an5\move(100.1,100.3,900.7,500.9)\fad(500,500)}Hello']);

      expect(watchPictures(sut, [for (var moment = 1100; moment < 10900; moment += 33) moment]), hasLength(1));
    });

    test('draws what is wider than any picture may be, such as news that run across', () async {
      final sut = _Drawing([
        '{\\an7\\move(-3000,200,-3100,200,0,10000)\\p1\\bord0\\shad0}m 0 0 l 40000 0 40000 10 0 10',
      ]);

      for (final moment in [1000, 1033, 1066]) {
        expect((await sut.draw(moment))?.place, within(distance: 1, from: const Rect.fromLTWH(0, 200, 1280, 10)));
      }
    });

    test('is as sharp as the screen, and over the video wherever that is', () async {
      final sut = _Drawing([place + _block]);

      final ink = await sut.draw(5000, video: const Rect.fromLTWH(160, 0, 960, 720), pixelRatio: 2);

      expect(ink?.place, within(distance: 1, from: const Rect.fromLTWH(385, 200, 75, 100)));
    });
  });

  for (final seed in [3, 4, 5, 6]) {
    test('draws whatever a file asks for, however little sense it makes ($seed)', () async {
      final random = Random(seed);
      T pick<T>(List<T> all) => all[random.nextInt(all.length)];
      const names = [
        ...['fs', 'fscx', 'fscy', 'fsp', 'frx', 'fry', 'frz', 'fax', 'fay', 'bord', 'xbord', 'ybord', 'shad', 'xshad'],
        ...['blur', 'be', 'an', 'q', 'p', 'pbo', 'k', 'kf', 'ko', 'kt', 'b', 'i', 'u', 's', '1a', '3a', '4a', 'c', 'r'],
        ...['pos', 'move', 'org', 'fad', 'fade', 'clip', 'iclip', 't', 'fe'],
      ];
      const values = ['', '0', '1', '-1', '4', '30', '-90', '0.001', '1e9', '-1e9', '&HFF&', '+5', 'x'];
      const words = [
        'a',
        ' ',
        r'\N',
        'm 0 0 l 100 0 100 100',
        'm 5 5 b 1e9 0 -1e9 1e9 3 3 s 0 0 1 1 2 2 3 3 c',
        '\u05D0',
        '\u{1F600}',
      ];
      String newCodes() => [
        for (var i = 0; i < 6; i++)
          switch (pick(names)) {
            't' =>
              '\\t(${pick(values)},${pick(values)},${pick(values)},\\${pick(names)}${pick(values)}\\clip(1,2,3,4))',
            'clip' || 'iclip' when random.nextBool() => '\\iclip(${pick(words)})',
            final name && ('pos' || 'org' || 'fad') => '\\$name(${pick(values)},${pick(values)})',
            final name && ('move' || 'clip' || 'iclip') =>
              '\\$name(${[for (var i = 0; i < 4; i++) pick(values)].join(',')})',
            'fade' => '\\fade(${[for (var i = 0; i < 7; i++) pick(values)].join(',')})',
            final name => '\\$name${pick(values)}',
          },
      ].join();

      for (var round = 0; round < 100; round++) {
        final sut = _Drawing([
          for (var i = 0; i < 4; i++)
            newEvent(
              [for (var i = 0; i < 3; i++) '{${newCodes()}}${pick(words)}'].join(),
              effect: pick(['', '', 'Banner;0', 'Scroll up;1e9;-5;3']),
            ),
        ]);

        for (final moment in [1000, 1040, 5000]) {
          await sut.draw(moment);
        }
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  group('When something else is on screen', () {
    test('lines move up, and signs stay', () async {
      const free = Rect.fromLTRB(0, 0, 1280, 500);
      final line = await _Drawing(['Hello']).draw(5000);
      final moved = await _Drawing(['Hello']).draw(5000, free: free);
      final high = await _Drawing([r'{\an8}Hello']).draw(5000);
      final sign = '{\\an7\\pos(300,600)}$_block';

      expect(line!.place.bottom, inInclusiveRange(660, 700));
      expect(moved!.place.bottom, inInclusiveRange(470, 502));
      expect(moved.place.size, line.place.size);
      expect((await _Drawing([r'{\an8}Hello']).draw(5000, free: free))?.place, high?.place);
      expect((await _Drawing([sign]).draw(5000, free: free))?.place, const Rect.fromLTWH(300, 600, 100, 100));
    });

    test('a line that runs out of the video stays as large as it is', () async {
      final sut = _Drawing(['{\\q2}${'Hello there ' * 12}']);

      final alone = await sut.draw(5000);
      final moved = await sut.draw(5000, free: const Rect.fromLTRB(0, 0, 1280, 500));

      for (final ink in [alone, moved]) {
        expect(ink!.place.width, greaterThan(1256));
        expect(ink.place.height, alone!.place.height);
      }
      expect(moved!.place.bottom, inInclusiveRange(470, 502));
    });

    test('a line shows its whole edge where it moves to, also what ran out of the video', () async {
      final sut = _Drawing([newEvent(r'{\bord20\shad0}Hello', margins: '0,0,1')]);
      final whole = await _Drawing([r'{\an5\bord20\shad0}Hello']).draw(5000);

      final low = await sut.draw(5000);
      final moved = await sut.draw(5000, free: const Rect.fromLTRB(0, 0, 1280, 500));

      expect(low!.place.height, lessThan(whole!.place.height - 10));
      expect(moved!.place.size, within(distance: 1, from: whole.place.size));
    });

    test('lines go beside a menu, smaller when they have to', () async {
      const free = Rect.fromLTRB(0, 0, 700, 720);

      final short = await _Drawing([r'{\an3}Hello']).draw(5000, free: free);
      final long = await _Drawing(['{\\q2}${'Hello there ' * 5}']).draw(5000, free: free);

      // Shadows may reach out a little.
      expect(short!.place.right, inInclusiveRange(690, 702));
      expect(long!.place.right, inInclusiveRange(690, 702));
    });
  });

  test('A text is split where it is read the other way, and where it goes on elsewhere', () {
    final sut = StyledScribe(const TextStyle(fontFamily: 'Figtree'));
    const text = 'ab \u05D0\u05D1 12 cd';
    final whole = sut.write((
      text: text,
      face: null,
      weight: 400,
      spacing: 0,
      hasKerning: true,
      isRightToLeft: false,
      isUpright: false,
    ), color: 0);

    final parts = [
      for (final part in sut.findParts(whole, (_) => true)) (text.substring(part.from, part.to), part.isRightToLeft),
    ];

    expect(parts, [('ab ', false), ('\u05D0\u05D1 ', true), ('12', false), (' cd', false)]);
  });

  test('What a shape cuts is worked out once for as long as the shape is there', () {
    final sut = StyledScribe(const TextStyle());
    final shape = StyledShape.read('m 0 0 l 100 0 100 100 0 100');
    Path cut(StyledShape shape, {Rect? outOf}) => sut.cut(shape, scaleX: 2, scaleY: 1, outOf: outOf);

    final (inner, outer) = (cut(shape), cut(shape, outOf: _screen));

    expect((inner.contains(const Offset(150, 50)), outer.contains(const Offset(150, 50))), (true, false));
    expect(cut(shape), same(inner));
    expect(cut(shape, outOf: _screen), same(outer));
  });

  test('A font is handed to the engine once, and no more when there are too many, which is said once', () async {
    FontFace newFace(String name, {int filling = 0}) =>
        FontFace.readAll(newFont(family: name, filling: filling)).single;
    final sut = StyledFonts.shared;
    final logger = _Notes();
    final (first, again, large) = (newFace('Once'), newFace('Once'), newFace('Large', filling: 97 << 20));

    expect(await sut.add(first, logger: logger), isTrue);
    expect(await sut.add(again, logger: logger), isTrue);
    expect(logger.notes, isEmpty);
    expect(await sut.add(large, logger: logger), isFalse);
    expect(await sut.add(large, logger: logger), isFalse);

    expect(logger.notes.single, contains('large'));
    expect([first, again, large].map((face) => face.takeBytes()), everyElement(isNull));
  });

  group('A film with styled subtitles', () {
    const length = Duration(minutes: 90);
    const font = '/Videos/story/story/Attachments/4';
    final film = {
      'Id': 'story',
      'Name': 'The Story',
      'Type': 'Movie',
      'MediaType': 'Video',
      'RunTimeTicks': length.inTicks,
      'MediaSources': [
        {
          'Id': 'story',
          'Container': 'mkv',
          'Bitrate': 30000000,
          'RunTimeTicks': length.inTicks,
          'SupportsDirectPlay': true,
          'DefaultSubtitleStreamIndex': 2,
          'MediaAttachments': [
            {'Index': 4, 'FileName': 'arial.ttf', 'MimeType': 'application/x-truetype-font', 'DeliveryUrl': font},
          ],
          'MediaStreams': [
            {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'Width': 1920, 'Height': 1080},
            {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'DisplayTitle': 'Japanese'},
            {'Type': 'Subtitle', 'Index': 2, 'Codec': 'ass', 'DisplayTitle': 'Signs', 'IsTextSubtitleStream': true},
            {'Type': 'Subtitle', 'Index': 3, 'Codec': 'subrip', 'DisplayTitle': 'Danish', 'IsTextSubtitleStream': true},
          ],
        },
      ],
    };

    Future<TestContext> play(
      WidgetTester tester, {
      Uint8List? file,
      Future<Uint8List>? whole,
      bool hasFile = true,
      List<InnerTrack> inside = const [],
      void Function(PersonPreferences person)? prefer,
    }) async {
      Map<String, Object?> say(String text) => {
        'TrackEvents': [
          {'Text': text, 'StartPositionTicks': 0, 'EndPositionTicks': const Duration(minutes: 1).inTicks},
        ],
      };
      final ctx = TestContext(tester, {
        'POST /Items/story/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': film['MediaSources']},
        'GET /Videos/story/story/Subtitles/2/0/Stream.js': say('In words'),
        'GET /Videos/story/story/Subtitles/3/0/Stream.js': say('Goddag'),
      });
      if (hasFile) {
        ctx.server.files['/Videos/story/story/Subtitles/2/0/Stream.ass'] =
            whole ?? file ?? newStyled(['{\\an7\\pos(900,80)}$_block', newEvent('Hello', end: '0:20:00.00')]);
      }
      prefer?.call(PersonPreferences(ctx.platform.store, 's1/u1'));
      ctx.platform.player.inside = inside;
      await ctx.start();
      await ctx.play(film);
      ctx.platform.player.sessions.last.position = const Duration(seconds: 2);
      await ctx.settle();
      return ctx;
    }

    Future<void> openLook(TestContext ctx) async {
      await ctx.press([down, right, right, select]);
      await ctx.choose('Subtitle timing and style');
    }

    testWidgets('shows them on time and out of the way of the controls', (tester) async {
      final ctx = await play(tester);
      expect(tester.widget<StyledView>(find.byType(StyledView)).insets.bottom, greaterThan(100));

      await ctx.settle(const Duration(seconds: 6));

      expect(tester.widget<StyledView>(find.byType(StyledView)).insets, EdgeInsets.zero);
      expect(await ctx.brightestIn(const Rect.fromLTWH(910, 90, 80, 80)), const Color(0xFFFFFFFF));
      expect((await ctx.brightestIn(const Rect.fromLTWH(560, 610, 80, 30))).computeLuminance(), greaterThan(0.9));

      ctx.platform.player.sessions.last.position = const Duration(seconds: 12);
      await ctx.settle();
      expect((await ctx.brightestIn(const Rect.fromLTWH(910, 90, 80, 80))).a, 0);
      await ctx.finish();
    });

    for (final (name, count, pace) in [
      ('moves at its pace again as soon as less is drawn', 40, greaterThan(7)),
      ('moves slowly while nothing can be left out', 1, lessThan(4)),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await play(
          tester,
          file: newStyled(List.filled(count, r'{\an7\pos(500,300)\blur5\t(\frz3600)}Turning')),
        );
        final canvas = tester.renderObject(
          find.descendant(of: find.byType(StyledView), matching: find.byType(CustomPaint)),
        );
        var pictures = 0;
        debugOnProfilePaint = (object) => pictures += object == canvas ? 1 : 0;
        addTearDown(() => debugOnProfilePaint = null);
        Future<int> countPictures() async {
          pictures = 0;
          for (var i = 0; i < 10; i++) {
            ctx.platform.player.sessions.last.position += const Duration(milliseconds: 33);
            await tester.pump(const Duration(milliseconds: 33));
          }
          return pictures;
        }

        expect(await countPictures(), greaterThan(7));

        tester.binding.platformDispatcher.onReportTimings!([
          FrameTiming(
            vsyncStart: 0,
            buildStart: 0,
            buildFinish: 0,
            rasterStart: 0,
            rasterFinish: const Duration(milliseconds: 150).inMicroseconds,
            rasterFinishWallTime: 0,
          ),
        ]);

        expect(await countPictures(), pace);
        debugOnProfilePaint = null;
        await ctx.finish();
      });
    }

    testWidgets('come out of the film at first, and nobody sees the change to those of the server', (tester) async {
      final whole = Completer<Uint8List>();
      const sign = r'{\an7\pos(900,80)}' + _block;
      const area = Rect.fromLTWH(910, 90, 80, 80);
      final ctx = await play(
        tester,
        whole: whole.future,
        inside: [
          (kind: SubtitleKind.styled, language: null, header: String.fromCharCodes(newStyled(const []))),
          (kind: SubtitleKind.text, language: null, header: null),
        ],
      );
      expect(find.byType(StyledView), findsNothing);

      ctx.server.files[font] = newFont(family: 'Arial');
      final session = ctx.platform.player.sessions.last;
      session.inner[0]!.add([
        const InnerCue(start: Duration(seconds: 1), end: Duration(seconds: 10), text: '0,0,Default,,0,0,0,,$sign'),
      ]);
      await ctx.settle();
      expect(await ctx.brightestIn(area), const Color(0xFFFFFFFF));
      final before = tester.widget<StyledView>(find.byType(StyledView)).subtitles;
      expect(before.fonts.value, isNotEmpty);
      whole.complete(newStyled([sign]));

      for (var pictures = 0; pictures < 6; pictures++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(await ctx.brightestIn(area), const Color(0xFFFFFFFF), reason: 'picture $pictures');
      }
      expect(tester.widget<StyledView>(find.byType(StyledView)).subtitles, isNot(before));
      await ctx.finish();
    });

    testWidgets('show what comes out of the film while it stands still', (tester) async {
      final ctx = await play(
        tester,
        hasFile: false,
        inside: [
          (kind: SubtitleKind.styled, language: null, header: String.fromCharCodes(newStyled(const []))),
          (kind: SubtitleKind.text, language: null, header: null),
        ],
      );
      InnerCue at(int second, String text) => InnerCue(
        start: Duration(seconds: second),
        end: Duration(seconds: second + 9),
        text: '$second,0,Default,,0,0,0,,$text',
      );
      final session = ctx.platform.player.sessions.last;
      session.inner[0]!.add([at(100, 'Later')]);
      await ctx.press([LogicalKeyboardKey.mediaPause]);
      await ctx.settle();
      expect((await ctx.brightestIn(const Rect.fromLTWH(910, 90, 80, 80))).a, 0);

      session.inner[0]!.add([at(1, '{\\an7\\pos(900,80)}$_block')]);
      await tester.pump();
      await tester.pump();

      expect(await ctx.brightestIn(const Rect.fromLTWH(910, 90, 80, 80)), const Color(0xFFFFFFFF));
      await ctx.finish();
    });

    testWidgets('can be shown in the look of the person instead, at once', (tester) async {
      final ctx = await play(tester);
      await openLook(ctx);
      expect(find.text('As the file has them'), findsOneWidget);
      expect(find.text('Size'), findsNothing);
      await ctx.shoot('styled_look');

      await ctx.choose('Styled subtitles');
      await ctx.choose('In my own look');

      expect(find.byType(StyledView), findsNothing);
      expect(find.text('In words'), findsOneWidget);
      expect(find.text('Size'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has no such choice for plain subtitles', (tester) async {
      final ctx = await play(tester);
      await ctx.session.player.playback.selectSubtitle(3);
      await ctx.settle();

      await openLook(ctx);

      expect(find.text('Styled subtitles'), findsNothing);
      expect(find.text('Size'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('shows the words when the file cannot be had', (tester) async {
      final ctx = await play(tester, hasFile: false);

      expect(find.byType(StyledView), findsNothing);
      expect(find.text('In words'), findsOneWidget);
      expect(find.textContaining("couldn't"), findsNothing);
      await ctx.finish();
    });

    testWidgets('says so when the file is more than a TV can hold, and how the server can help', (tester) async {
      final ctx = await play(tester, file: Uint8List(styledFileBytes + 1));

      // Only what happens while the video is on screen is told.
      for (final choice in ['Off', 'Signs']) {
        await ctx.press([down, select]);
        await ctx.choose(choice);
      }
      expect(find.text('In words'), findsNothing);
      expect(find.textContaining("The subtitles couldn't be loaded. Under Subtitles"), findsOneWidget);

      await ctx.press([down, select]);
      await ctx.shoot('styled_too_large');
      final plays = ctx.platform.player.sessions.length;
      await ctx.choose('Let your server draw them in');

      expect(ctx.platform.player.sessions.length, plays + 1);
      await ctx.finish();
    });

    testWidgets('leaves everything as it was for those who want their own look', (tester) async {
      final ctx = await play(tester, prefer: (person) => person.subtitleLook.value = SubtitleLook.own);

      expect(find.byType(StyledView), findsNothing);
      expect(find.text('In words'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has a second language at the top', (tester) async {
      final ctx = await play(tester);
      await ctx.session.player.playback.selectSecondSubtitle(3);
      await ctx.settle(const Duration(seconds: 6));

      expect(find.byType(StyledView), findsOneWidget);
      expect(tester.getCenter(find.text('Goddag')).dy, lessThan(200));
      await ctx.finish();
    });

    testWidgets('are shown where the video is when that is made larger', (tester) async {
      final ctx = await play(tester);
      await ctx.settle(const Duration(seconds: 6));

      ctx.services.preferences.pictureShape.value = PictureShape.zoom;
      await ctx.settle();

      expect(tester.widget<StyledView>(find.byType(StyledView)).shape, PictureShape.zoom);
      await ctx.finish();
    });
  });
}
