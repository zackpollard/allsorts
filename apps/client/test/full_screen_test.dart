import 'package:client/components/desk_text.dart';
import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/window_full_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _window = Size(1280, 800);
const _escape = LogicalKeyboardKey.escape;
const _f = LogicalKeyboardKey.keyF;

void main() {
  bool isFilled(TestContext ctx) => ctx.platform.fullScreen!.isOn.value;

  Future<void> press(TestContext ctx, LogicalKeyboardKey key) async {
    await ctx.press([key]);
    await ctx.settleMessages();
    await ctx.settle();
  }

  for (final key in [_f, LogicalKeyboardKey.f11]) {
    testWidgets('${key.debugName} fills the screen and brings the window back', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: _window);

      await press(ctx, key);
      expect(isFilled(ctx), isTrue);
      await press(ctx, key);

      expect(isFilled(ctx), isFalse);
      await ctx.finish();
    });
  }

  testWidgets('Alt and Enter fill the screen, and what has focus is not pressed', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.play(newFilm(1));

    await ctx.chord(LogicalKeyboardKey.altLeft, enterKey);
    await ctx.settleMessages();

    expect(isFilled(ctx), isTrue);
    expect(ctx.session.player.isMoving, isTrue);
    await ctx.finish();
  });

  testWidgets('Escape brings the window back before it goes back', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.play(newFilm(1));
    await ctx.platform.fullScreen!.set(isOn: true);

    await press(ctx, _escape);
    expect(isFilled(ctx), isFalse);
    expect(find.byType(PlayerScreen), findsOneWidget);
    // The controls go first, as with every key.
    await press(ctx, _escape);
    await press(ctx, _escape);

    expect(find.byType(PlayerScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('what began during a video goes on to the next one, and ends with the last', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.play(newFilm(1));
    await press(ctx, _f);

    await ctx.play(newFilm(2));
    expect(isFilled(ctx), isTrue);
    await ctx.session.player.stop();
    await ctx.settle();

    expect(isFilled(ctx), isFalse);
    await ctx.finish();
  });

  testWidgets('what began before a video stays after it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await press(ctx, _f);
    await ctx.play(newFilm(1));

    await ctx.session.player.stop();
    await ctx.settle();

    expect(isFilled(ctx), isTrue);
    await ctx.finish();
  });

  testWidgets('a window that someone brought back during the video is left alone after it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.play(newFilm(1));
    await press(ctx, _f);
    await press(ctx, _f);

    await ctx.session.player.stop();
    await ctx.settle();
    await press(ctx, _f);

    expect(isFilled(ctx), isTrue);
    await ctx.finish();
  });

  testWidgets('someone typing keeps the letter, and F11 is not one', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(isSignedIn: false, window: _window);
    await ctx.press([enterKey]);
    await ctx.type('f');
    expect(DeskText.inUse!.textEditingValue.text, 'f');
    expect(isFilled(ctx), isFalse);

    await press(ctx, LogicalKeyboardKey.f11);

    expect(isFilled(ctx), isTrue);
    await ctx.finish();
  });

  testWidgets('a TV has nothing to fill', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    expect(await tester.sendKeyEvent(_f), isFalse);
    await ctx.finish();
  });

  group('the window of a computer', () {
    const channel = MethodChannel('client/full_screen');
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    final wishes = <Object?>[];

    setUp(() {
      wishes.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        wishes.add(call.arguments);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    Future<void> say({required bool isOn}) => messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('isOn', isOn)),
      (_) {},
    );

    test('is asked, and says itself how it is', () async {
      final sut = WindowFullScreen()..toggle();
      await Future<void>.delayed(Duration.zero);
      expect(wishes, [true]);
      expect(sut.isOn.value, isFalse);

      await say(isOn: true);

      expect(sut.isOn.value, isTrue);
    });

    group('that a Mac has closed in full screen', () {
      late WindowFullScreen screen;

      Future<TestContext> start(WidgetTester tester) async {
        final ctx = TestContext(tester, const {});
        await ctx.begin(window: _window);
        ctx.platform.setWindow(isThere: true);
        ctx.platform.fullScreen = screen = WindowFullScreen(hasWindow: ctx.platform.hasWindow);
        await ctx.openApp();
        return ctx;
      }

      /// macOS says so just as if someone had left full screen.
      Future<void> close(TestContext ctx) async {
        ctx.platform.setWindow(isThere: false);
        await say(isOn: false);
        await ctx.settle();
      }

      testWidgets('comes back as a window with the video that began it', (tester) async {
        final ctx = await start(tester);
        await ctx.play(newFilm(1));
        await say(isOn: true);

        await close(ctx);
        expect(wishes, [false]);
        ctx.platform.setWindow(isThere: true);
        await ctx.settle();

        expect(find.byType(PlayerScreen), findsOneWidget);
        expect(wishes, [false]);
        expect(screen.isOn.value, isFalse);
        await ctx.finish();
      });

      testWidgets('stays so after a video that came later', (tester) async {
        final ctx = await start(tester);
        await say(isOn: true);
        await ctx.play(newFilm(1));

        await close(ctx);
        await say(isOn: true);
        ctx.platform.setWindow(isThere: true);
        await ctx.session.player.stop();
        await ctx.settle();

        expect(wishes, isEmpty);
        expect(screen.isOn.value, isTrue);
        await ctx.finish();
      });
    });
  });
}
