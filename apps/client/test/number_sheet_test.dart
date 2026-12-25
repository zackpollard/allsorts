import 'package:client/components/digit_pad.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/tv_keyboard.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/screens/live_tv/number_sheet.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'live_tv_server.dart';
import 'test_mouse.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

void main() {
  /// Channels 1 to 11, and 10.1 and 10.2 in place of 10.
  LiveTvServer newDottedServer(WidgetTester tester) {
    final numbers = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '10.1', '10.2', '11'];
    return LiveTvServer(
      tester,
      answers: {
        'GET /LiveTv/Channels': (ApiRequest _) => newPage([
          for (final (index, number) in numbers.indexed) newChannel(index + 1, extra: {'ChannelNumber': number}),
        ]),
      },
    );
  }

  Finder key(String character) => find.descendant(of: find.byType(DigitPad), matching: find.text(character));

  Finder inSheet(String text) => find.descendant(of: find.byType(NumberSheet), matching: find.text(text));

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.tester.pump(const Duration(milliseconds: 100));
  }

  /// Taps each of these characters.
  Future<void> dial(TestContext ctx, String number) async {
    for (final character in number.split('')) {
      await tap(ctx, key(character));
    }
  }

  /// Someone with a phone or a tablet has the sheet open.
  Future<TestContext> open(
    LiveTvServer server, {
    LiveTvTab tab = LiveTvTab.channels,
    Size phone = _phone,
    EdgeInsets edges = _edges,
    double textScale = 1,
  }) async {
    final ctx = await server.open(tab: tab, phone: phone, edges: edges);
    setDevice(ctx.tester, edges: edges, textScale: textScale);
    await ctx.settle();
    await tap(ctx, find.byIcon(AppIcons.number));
    await ctx.settle();
    expect(find.byType(NumberSheet), findsOneWidget);
    return ctx;
  }

  List<String> opened(TestContext ctx) => [
    for (final request in ctx.server.requests)
      if (request.uri.path.endsWith('/PlaybackInfo')) request.uri.pathSegments[1],
  ];

  group('a number that is tapped', () {
    for (final (name, channels, number) in [
      ('leads there at once when it is the only one that begins so', 12, '7'),
      ('leads there at once with its last digit', 12, '12'),
      ('leads there at once among very many', 900, '451'),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await open(LiveTvServer(tester, channels: channels));

        await dial(ctx, number);
        await ctx.settle();

        expect(opened(ctx), ['c$number']);
        expect(find.byType(NumberSheet), findsNothing);
        await ctx.finish();
      });
    }

    testWidgets('waits a moment when longer ones begin like it', (tester) async {
      final ctx = await open(LiveTvServer(tester));
      await dial(ctx, '1');
      await ctx.settle();
      expect(inSheet('Channel 1'), findsOneWidget);
      expect(inSheet('Show 1-0'), findsOneWidget);
      expect(opened(ctx), isEmpty);
      await ctx.shoot('number_waits');

      await ctx.settle(dialPause);

      expect(opened(ctx), ['c1']);
      await ctx.finish();
    });

    testWidgets('need not be waited for', (tester) async {
      final ctx = await open(LiveTvServer(tester));
      await dial(ctx, '1');

      await tap(ctx, inSheet(t('watch')));

      expect(opened(ctx), ['c1']);
      await ctx.finish();
    });

    testWidgets('can have its last digit taken back', (tester) async {
      final ctx = await open(LiveTvServer(tester, channels: 300));
      await dial(ctx, '24');
      expect(inSheet('24'), findsWidgets);

      await tap(ctx, find.byIcon(AppIcons.erase));
      await tap(ctx, inSheet(t('watch')));

      expect(opened(ctx), ['c2']);
      await ctx.finish();
    });
  });

  group('a number that nobody has', () {
    testWidgets('leaves the sheet open for another one', (tester) async {
      final ctx = await open(LiveTvServer(tester));
      await dial(ctx, '13');
      expect(inSheet(t('channel_number_unknown')), findsOneWidget);
      await ctx.shoot('number_unknown');

      await ctx.settle(dialPause * 1.5);
      expect(inSheet(t('channel_number_type')), findsOneWidget);
      expect(opened(ctx), isEmpty);
      await dial(ctx, '8');

      await ctx.settle();
      expect(opened(ctx), ['c8']);
      await ctx.finish();
    });

    testWidgets('has nothing to watch', (tester) async {
      final ctx = await open(LiveTvServer(tester));
      await tap(ctx, inSheet(t('watch')));
      await dial(ctx, '13');
      await tap(ctx, inSheet(t('watch')));

      expect(inSheet(t('channel_number_unknown')), findsOneWidget);
      expect(opened(ctx), isEmpty);
      await ctx.finish();
    });
  });

  group('two channels below one number', () {
    testWidgets('are there to choose from', (tester) async {
      final ctx = await open(newDottedServer(tester));
      await dial(ctx, '10');
      await ctx.settle();
      expect(inSheet('10.1'), findsOneWidget);
      expect(inSheet('10.2'), findsOneWidget);
      expectTargets(tester);
      await ctx.shoot('number_choice');

      await tap(ctx, inSheet('10.2'));

      expect(opened(ctx), ['c11']);
      await ctx.finish();
    });

    testWidgets('the first is watched by itself', (tester) async {
      final ctx = await open(newDottedServer(tester));
      await dial(ctx, '10');

      await ctx.settle(dialPause * 1.5);

      expect(opened(ctx), ['c10']);
      await ctx.finish();
    });

    testWidgets('can be typed with the point, and stay in sight after it', (tester) async {
      final ctx = await open(newDottedServer(tester));
      await dial(ctx, '.10.');
      expect(inSheet('10.'), findsOneWidget);
      expect(inSheet('10.1'), findsOneWidget);
      expect(inSheet('10.2'), findsOneWidget);

      await dial(ctx, '2');
      await ctx.settle();

      expect(opened(ctx), ['c11']);
      await ctx.finish();
    });
  });

  testWidgets('waits for the next digit of someone who hears the screen, however long that takes', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      accessibleNavigation: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final ctx = await open(LiveTvServer(tester));

    await dial(ctx, '1');
    await ctx.settle(dialPause * 5);
    expect(inSheet('Channel 1'), findsOneWidget);
    expect(opened(ctx), isEmpty);
    await dial(ctx, '2');
    await ctx.settle();

    expect(opened(ctx), ['c12']);
    await ctx.finish();
  });

  testWidgets('says why it does not know the numbers', (tester) async {
    final server = LiveTvServer(tester);
    final ctx = await open(server);
    ctx.server.answers['GET /LiveTv/Channels'] = const ServerUnreachable('down');

    await dial(ctx, '5');

    expect(inSheet(describeError(const ServerUnreachable('down'))), findsOneWidget);
    await ctx.settle(dialPause * 1.5);
    expect(find.byType(NumberSheet), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a keyboard types into the open sheet', (tester) async {
    final ctx = await open(LiveTvServer(tester, channels: 300));
    ctx.platform.atHand.value = onDesk;

    await ctx.press([...digits('24'), LogicalKeyboardKey.backspace, enterKey]);

    expect(opened(ctx), ['c2']);
    await ctx.finish();
  });

  testWidgets('a pull closes the sheet and forgets the number', (tester) async {
    final ctx = await open(LiveTvServer(tester));
    await dial(ctx, '1');

    final number = tester.getCenter(inSheet('1').first);
    await ctx.fingers.pull(number, number + const Offset(0, 400));
    await ctx.settle(dialPause * 1.5);

    expect(find.byType(NumberSheet), findsNothing);
    expect(opened(ctx), isEmpty);
    await ctx.finish();
  });

  testWidgets('the guide watches the channel too', (tester) async {
    final ctx = await open(LiveTvServer(tester), tab: LiveTvTab.guide);

    await dial(ctx, '7');
    await ctx.settle();

    expect(opened(ctx), ['c7']);
    await ctx.finish();
  });

  group('has keys for fingers', () {
    for (final (name, phone, edges, textScale) in [
      ('on a phone', _phone, _edges, 1.0),
      ('on a small phone', const Size(360, 640), const EdgeInsets.symmetric(vertical: 24), 1.0),
      ('on a phone that lies on its side', const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21), 1.0),
      ('on a tablet', const Size(820, 1180), const EdgeInsets.only(top: 24, bottom: 20), 1.0),
      ('in very large texts', _phone, _edges, 2.0),
      ('in very large texts on a small phone', const Size(360, 640), EdgeInsets.zero, 2.0),
      ('in the smallest window', const Size(320, 320), EdgeInsets.zero, 1.0),
      ('in a window that is hardly higher', const Size(320, 480), EdgeInsets.zero, 1.0),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await open(newDottedServer(tester), phone: phone, edges: edges, textScale: textScale);
        await ctx.shoot('number_empty_${name.replaceAll(' ', '_')}');
        final before = tester.getCenter(key('5'));

        await dial(ctx, '10');
        await ctx.settle();

        await ctx.shoot('number_${name.replaceAll(' ', '_')}');
        expect(tester.getCenter(key('5')), before);
        expect(inSheet('10.1').hitTestable(), findsOneWidget);
        expect(inSheet(t('watch')).hitTestable(), findsOneWidget);
        expectTargets(tester);
        await ctx.finish();
      });
    }
  });

  group('is no sheet', () {
    testWidgets('on a TV', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels);
      await ctx.press([up, right, select]);

      expect(find.byType(TvKeyboard), findsOneWidget);
      expect(find.byType(NumberSheet), findsNothing);
      await ctx.finish();
    });

    testWidgets('in a large window, where someone has a keyboard', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels, window: const Size(1280, 800));
      await TestMouse(ctx).click(find.byIcon(AppIcons.number));

      expect(find.text(t('channel_number_type')), findsOneWidget);
      expect(find.byType(DigitPad), findsNothing);
      await ctx.finish();
    });

    testWidgets('when someone types without asking for it', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels, phone: _phone, edges: _edges);

      await ctx.press(digits('1'));

      expect(find.text('Channel 1'), findsWidgets);
      expect(find.byType(NumberSheet), findsNothing);
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });
  });

  testWidgets('a narrow window of a computer has keys to click', (tester) async {
    final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels, window: const Size(480, 700));
    final mouse = TestMouse(ctx);
    await mouse.click(find.byIcon(AppIcons.number));

    await mouse.click(key('7'));

    expect(opened(ctx), ['c7']);
    await ctx.finish();
  });
}
