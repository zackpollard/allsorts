import 'dart:async';

import 'package:client/components/digit_pad.dart';
import 'package:client/components/step_row.dart';
import 'package:client/components/tv_keyboard.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/screens/custom_quality.dart';
import 'package:client/screens/home_shell.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'test_mouse.dart';

const _phone = Size(390, 844);
const _codecs = ['h264', 'hevc', 'av1'];

/// The page over the first one, and what came of it.
class _Opened {
  _Opened(this.ctx);

  final TestContext ctx;
  final asked = <Quality>[];
  final chosen = <CustomQuality?>[];

  bool get isOpen => find.byType(StepRow).evaluate().isNotEmpty;

  StepRow row(String label) =>
      ctx.tester.widgetList<StepRow>(find.byType(StepRow)).firstWhere((row) => row.label == label);

  String valueOf(String label) => row(label).valueAt(0)!;

  Finder arrow(String label, {required bool isMore}) => find.descendant(
    of: find.byWidgetPredicate((widget) => widget is StepRow && widget.label == label),
    matching: find.byIcon(isMore ? AppIcons.arrowRight : AppIcons.arrowLeft),
  );
}

void main() {
  Future<_Opened> open(
    WidgetTester tester, {
    CustomQuality start = const CustomQuality(most: 4000000),
    Set<String> switchedOff = const {},
    Future<Set<String>> Function()? findSwitchedOff,
    Future<List<String>> Function(Quality quality)? foretell,
    bool isGeneral = false,
    bool isReady = false,
    bool isAdministrator = false,
    Size? window,
    Size? phone,
    double textScale = 1,
  }) async {
    final ctx = TestContext(tester, {
      'GET /Users/Me': {
        'Id': 'u1',
        'Name': 'Zed',
        'Policy': {'IsAdministrator': isAdministrator},
      },
    });
    await ctx.start(window: window, phone: phone, textScale: textScale);
    final opened = _Opened(ctx);
    unawaited(
      putQualityTogether(
        tester.element(find.byType(HomeShell)),
        start: start,
        codecs: _codecs,
        findSwitchedOff: findSwitchedOff ?? () async => switchedOff,
        foretell: isGeneral
            ? null
            : (quality) {
                opened.asked.add(quality);
                return foretell?.call(quality) ?? Future.value(['Comes as $quality']);
              },
        isReady: isReady,
      ).then(opened.chosen.add),
    );
    await ctx.settle();
    return opened;
  }

  testWidgets('puts a codec, a resolution and a bitrate together with a remote', (tester) async {
    final sut = await open(tester);
    expect(
      [
        for (final label in ['Codec', 'Resolution', 'Bitrate']) sut.valueOf(label),
      ],
      ['Automatic', 'As in the file', '4 Mbps'],
    );
    await sut.ctx.shoot('custom-tv');

    await sut.ctx.press([right, right, right, right, down, left, left, left, down, left, down]);
    expect(
      [
        for (final label in ['Codec', 'Resolution', 'Bitrate']) sut.valueOf(label),
      ],
      ['AV1', '1080p', '3.8 Mbps'],
    );
    expect(sut.ctx.isHighlighted('Use this quality'), isTrue);
    await sut.ctx.shoot('custom-tv-chosen');
    await sut.ctx.press([select]);

    expect(sut.chosen, [const CustomQuality(codec: 'av1', lines: 1080, most: 3800000)]);
    expect(sut.isOpen, isFalse);
    await sut.ctx.finish();
  });

  testWidgets('leaves everything as it was when someone goes back', (tester) async {
    final sut = await open(tester);
    await sut.ctx.press([right]);
    await sut.ctx.back();

    expect(sut.chosen, [null]);
    await sut.ctx.finish();
  });

  testWidgets('starts on the button for someone who has a quality of their own', (tester) async {
    final sut = await open(tester, isReady: true, start: const CustomQuality(codec: 'hevc'));
    expect(sut.ctx.isHighlighted('Use this quality'), isTrue);

    await sut.ctx.press([up]);
    expect(sut.ctx.isHighlighted('Bitrate'), isTrue);
    await sut.ctx.press([down, select]);

    expect(sut.chosen, [const CustomQuality(codec: 'hevc')]);
    await sut.ctx.finish();
  });

  testWidgets('has nothing to use before anything is chosen', (tester) async {
    final sut = await open(tester, isReady: true, start: const CustomQuality());
    expect(find.text('Use this quality'), findsNothing);
    expect(find.text(t('custom_empty')), findsOneWidget);
    expect(sut.ctx.isHighlighted('Codec'), isTrue);
    expect(sut.asked, isEmpty);

    await sut.ctx.press([down, down, down, right]);
    expect(sut.valueOf('Bitrate'), 'As in the file');
    await sut.ctx.press([left]);

    expect(sut.valueOf('Bitrate'), '120 Mbps');
    expect(find.text('Use this quality'), findsOneWidget);
    await sut.ctx.finish();
  });

  testWidgets('goes faster the longer a key is held', (tester) async {
    final sut = await open(tester);
    await sut.ctx.press([down, down]);
    await tester.sendKeyDownEvent(right);
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyRepeatEvent(right);
    }
    await tester.sendKeyUpEvent(right);
    await sut.ctx.settle();

    // One step for the press and each of the first five repeats, two for each of the next six, and four for the last.
    expect(sut.valueOf('Bitrate'), '${formatStep(6 + 12 + 4)} Mbps');
    await sut.ctx.finish();
  });

  group('what comes of it', () {
    testWidgets('is asked for a moment after the last change', (tester) async {
      final sut = await open(tester);
      expect(sut.asked, [const Quality.custom(CustomQuality(most: 4000000))]);
      expect(find.text('Comes as custom/-/-/4000000'), findsOneWidget);

      await sendKey(tester, right);
      await tester.pump(forecastPause * 0.5);
      expect(find.text(t('custom_asking')), findsOneWidget);
      await sendKey(tester, right);
      await tester.pump(forecastPause * 0.9);
      expect(sut.asked, hasLength(1));
      await sut.ctx.settle();

      expect(sut.asked.skip(1), [const Quality.custom(CustomQuality(codec: 'hevc', most: 4000000))]);
      expect(find.text('Comes as custom/hevc/-/4000000'), findsOneWidget);
      await sut.ctx.finish();
    });

    testWidgets('is never the answer to an older question', (tester) async {
      final answers = <Completer<List<String>>>[];
      final sut = await open(tester, foretell: (_) => (answers..add(Completer())).last.future);
      await sut.ctx.press([right]);
      answers.last.complete(['The new one']);
      await sut.ctx.settle();
      answers.first.complete(['The old one']);
      await sut.ctx.settle();

      expect(find.text('The new one'), findsOneWidget);
      expect(find.text('The old one'), findsNothing);
      await sut.ctx.finish();
    });

    testWidgets('can stay unknown, and then the quality can still be used', (tester) async {
      final sut = await open(tester, foretell: (_) async => throw const ServerUnreachable('away'));
      expect(find.text(t('custom_silent')), findsOneWidget);

      await sut.ctx.press([down, down, down, select]);
      expect(sut.chosen.single, isNotNull);
      await sut.ctx.finish();
    });

    testWidgets('can be nothing that anybody knows', (tester) async {
      final sut = await open(tester, foretell: (_) async => const []);
      expect(find.text(t('custom_silent')), findsOneWidget);
      await sut.ctx.shoot('custom-silent');

      await sut.ctx.press([down, down, down, select]);
      expect(sut.chosen.single, isNotNull);
      await sut.ctx.finish();
    });

    testWidgets('no longer matters once somebody has left, also when the server fails after that', (tester) async {
      final forecast = Completer<List<String>>();
      final switches = Completer<Set<String>>();
      final sut = await open(tester, foretell: (_) => forecast.future, findSwitchedOff: () => switches.future);
      await sut.ctx.back();
      expect(sut.isOpen, isFalse);

      forecast.completeError(const ServerUnreachable('away'));
      switches.completeError(const ServerUnreachable('away'));
      await sut.ctx.settle();

      expect(tester.takeException(), isNull);
      expect(sut.ctx.logger.lines.where((line) => line.contains('away')), hasLength(2));
      await sut.ctx.finish();
    });

    testWidgets('is what holds for every title where none is meant', (tester) async {
      final sut = await open(tester, isGeneral: true, switchedOff: {'av1'});
      expect(find.text(t('custom_general')), findsOneWidget);
      expect(find.textContaining('switched off'), findsNothing);

      await sut.ctx.press([right, right, right]);
      expect(find.text('Switched off on your server'), findsOneWidget);
      expect(find.textContaining('AV1 is switched off on your server'), findsOneWidget);
      expect(find.textContaining('dashboard'), findsNothing);
      await sut.ctx.finish();
    });
  });

  testWidgets('tells an administrator where a codec is switched on', (tester) async {
    final sut = await open(
      tester,
      isGeneral: true,
      switchedOff: {'av1'},
      isAdministrator: true,
      start: const CustomQuality(codec: 'av1'),
    );

    expect(find.text('You can switch it on in the Dashboard, under Playback, Transcoding.'), findsOneWidget);
    await sut.ctx.shoot('custom-tv-switched-off');
    await sut.ctx.finish();
  });

  testWidgets('has all codecs in a list, with the reason beside one that is switched off', (tester) async {
    final sut = await open(tester, switchedOff: {'hevc'});
    await sut.ctx.press([select]);
    expect(sut.ctx.choices, ['Automatic', 'H.264', 'HEVC', 'AV1']);
    expect(find.text('Switched off on your server'), findsOneWidget);
    await sut.ctx.shoot('custom-tv-codecs');

    await sut.ctx.choose('HEVC');
    expect(sut.valueOf('Codec'), 'HEVC');
    await sut.ctx.press([select, up, up, select]);

    expect(sut.valueOf('Codec'), 'Automatic');
    await sut.ctx.finish();
  });

  testWidgets('keeps a codec from before that this device does not play any more', (tester) async {
    final sut = await open(tester, start: const CustomQuality(codec: 'vp9'));
    expect(sut.valueOf('Codec'), 'VP9');
    expect(sut.row('Codec').valueAt(1), isNull);
    await sut.ctx.finish();
  });

  group('a bitrate that is typed', () {
    testWidgets('begins with the digit of a remote that has some', (tester) async {
      final sut = await open(tester);
      await sut.ctx.press([down, down]);
      await sut.ctx.type('2');
      expect(find.byType(TvKeyboard), findsOneWidget);
      expect(find.byType(DigitPad), findsNothing);
      await sut.ctx.type('.55');
      expect(find.text('2.5'), findsOneWidget);
      await sut.ctx.shoot('custom-tv-number');

      await sut.ctx.press([down, down, down, right, right, right, select]);
      expect(sut.valueOf('Bitrate'), '2.5 Mbps');
      expect(sut.ctx.isHighlighted('Bitrate'), isTrue);
      await sut.ctx.finish();
    });

    testWidgets('comes from the keys on the screen of a TV', (tester) async {
      final sut = await open(tester);
      // The 6, the point beside the 0, and the 1.
      await sut.ctx.press([down, down, select, down, right, right, select, down, down, left, left, left, select]);
      await sut.ctx.press([up, up, up, select]);
      expect(find.text('6.1'), findsOneWidget);
      await sut.ctx.back();

      expect(sut.valueOf('Bitrate'), '4 Mbps');
      await sut.ctx.finish();
    });

    testWidgets('has to be one', (tester) async {
      final sut = await open(tester, window: const Size(1280, 800));
      await sut.ctx.press([down, down, select]);
      final range = t('bitrate_type', {'least': '0.3', 'most': '120'});
      expect(find.text(range), findsOneWidget);
      await sut.ctx.type('121');
      expect(find.text(range), findsOneWidget);
      await sut.ctx.press([select]);
      expect(find.byType(DigitPad), findsOneWidget);

      await sendKey(tester, LogicalKeyboardKey.backspace);
      await sut.ctx.type(',5');
      expect(find.text('12.5'), findsOneWidget);
      await sut.ctx.shoot('custom-computer-number');
      await sut.ctx.press([select]);

      expect(sut.valueOf('Bitrate'), '12.5 Mbps');
      await sut.ctx.finish();
    });

    testWidgets('is tapped on a phone', (tester) async {
      final sut = await open(tester, phone: _phone);
      Future<void> tap(Finder what) async {
        await sut.ctx.fingers.tap(tester.getCenter(what));
        await sut.ctx.settle();
      }

      await tap(find.text('4 Mbps'));
      Finder key(String character) => find.descendant(of: find.byType(DigitPad), matching: find.text(character));
      await tap(key('.'));
      await tap(key('7'));
      expect(find.text('0.7'), findsOneWidget);
      await sut.ctx.shoot('custom-phone-number');
      await tap(find.text('Done'));

      expect(sut.valueOf('Bitrate'), '700 kbps');
      await sut.ctx.finish();
    });
  });

  testWidgets('is set with taps, and then used', (tester) async {
    final sut = await open(tester, phone: _phone);
    Future<void> tap(Finder what) async {
      await sut.ctx.fingers.tap(tester.getCenter(what));
      await sut.ctx.settle();
    }

    await tap(sut.arrow('Codec', isMore: true));
    await tap(sut.arrow('Resolution', isMore: false));
    await tap(sut.arrow('Bitrate', isMore: true));
    expect(
      [
        for (final label in ['Codec', 'Resolution', 'Bitrate']) sut.valueOf(label),
      ],
      ['H.264', '4K', '4.5 Mbps'],
    );
    expect(sut.arrow('Codec', isMore: false), findsOneWidget);
    await sut.ctx.shoot('custom-phone');
    await tap(find.text('Resolution'));
    expect(sut.ctx.choices, ['360p', '480p', '720p', '1080p', '1440p', '4K', 'As in the file']);
    await tap(find.text('720p'));
    await tap(find.text('Use this quality'));

    expect(sut.chosen, [const CustomQuality(codec: 'h264', lines: 720, most: 4500000)]);
    await sut.ctx.finish();
  });

  testWidgets('stays where it is under a finger while the words below change', (tester) async {
    final sut = await open(
      tester,
      phone: _phone,
      foretell: (quality) async => [
        'What comes of this',
        if (quality.custom?.codec == 'h264') ...[
          'Why it is something else, in many words' * 2,
          'What to do about that',
        ],
      ],
    );
    final more = sut.arrow('Codec', isMore: true);
    final place = tester.getCenter(more);
    await sut.ctx.fingers.tap(place);
    await tester.pump();
    expect(find.text('Asking your server…'), findsOneWidget);
    expect(tester.getCenter(more), place);

    await sut.ctx.settle();
    expect(find.text('What to do about that'), findsOneWidget);
    await sut.ctx.fingers.tap(place);
    await sut.ctx.settle();
    expect(find.text('What to do about that'), findsNothing);
    expect((sut.valueOf('Codec'), tester.getCenter(more)), ('HEVC', place));
    await sut.ctx.finish();
  });

  testWidgets('stays where it is once it said more than usual', (tester) async {
    final sut = await open(
      tester,
      phone: _phone,
      foretell: (quality) async => [for (var i = 0; i < (quality.custom?.codec == null ? 9 : 1); i++) 'Reason $i'],
    );
    final more = sut.arrow('Codec', isMore: true);
    final place = tester.getCenter(more);
    await sut.ctx.fingers.tap(place);
    await sut.ctx.settle();
    expect((sut.valueOf('Codec'), tester.getCenter(more)), ('H.264', place));
    await sut.ctx.finish();
  });

  testWidgets('is set with clicks, and has the highlight where the mouse is', (tester) async {
    final sut = await open(tester, window: const Size(1280, 800));
    final mouse = TestMouse(sut.ctx);
    await mouse.pointAt(sut.arrow('Resolution', isMore: false));
    expect(sut.ctx.isHighlighted('Resolution'), isTrue);
    await mouse.press();
    expect(sut.valueOf('Resolution'), '4K');
    await sut.ctx.shoot('custom-computer');

    await mouse.pointAt(find.text('Use this quality'));
    await mouse.press();
    expect(sut.chosen.single?.lines, 2160);
    await sut.ctx.finish();
  });

  for (final (name, size, textScale) in [
    ('on a phone that lies on its side', const Size(844, 390), 1.0),
    ('on a small phone with large texts', const Size(360, 640), 2.0),
  ]) {
    testWidgets('has all of it in reach $name', (tester) async {
      final sut = await open(
        tester,
        phone: size,
        textScale: textScale,
        start: const CustomQuality(codec: 'av1', lines: 1080, most: 4000000),
        foretell: (_) async => [
          'Your server will make: AV1  ·  1080p  ·  about 4 Mbps  ·  about 2.1 GB',
          'HDR is lost.',
        ],
      );
      await sut.ctx.shoot('custom-${size.width.round()}-$textScale');
      await sut.ctx.press([down, down, down, down]);
      expect(sut.ctx.isHighlighted('Use this quality'), isTrue);
      await sut.ctx.press([up]);
      await sut.ctx.fingers.tap(tester.getCenter(find.text('4 Mbps')));
      await sut.ctx.settle();
      await sut.ctx.shoot('custom-${size.width.round()}-$textScale-number');

      expect(tester.getRect(find.text('Done')).bottom, lessThanOrEqualTo(size.height));
      await sut.ctx.finish();
    });
  }
}

/// The bitrate so many steps above 4 Mbps.
String formatStep(int steps) => '${stepBitrate(4000000, by: steps)! ~/ 1000000}';
