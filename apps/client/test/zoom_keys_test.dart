import 'package:client/components/option_menu.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/player_controls.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart';

const _control = LogicalKeyboardKey.controlLeft;
const _meta = LogicalKeyboardKey.metaLeft;
const _alt = LogicalKeyboardKey.altLeft;
const _plus = LogicalKeyboardKey.add;
const _minus = LogicalKeyboardKey.minus;
const _zero = LogicalKeyboardKey.digit0;
const _window = Size(1920, 1080);

extension on TestContext {
  /// Presses [key] while the others are held.
  Future<void> pressWith(List<LogicalKeyboardKey> held, LogicalKeyboardKey key, {PhysicalKeyboardKey? physical}) async {
    for (final other in held) {
      await tester.sendKeyDownEvent(other);
    }
    // As on most keyboards. The test does not know where it is.
    await tester.sendKeyEvent(key, physicalKey: key == _plus ? PhysicalKeyboardKey.equal : physical);
    for (final other in held.reversed) {
      await tester.sendKeyUpEvent(other);
    }
    await tester.pump();
  }

  int get zoom => services.preferences.zoom.value;
}

void main() {
  Future<TestContext> startAtDesk(WidgetTester tester, {int zoom = 100}) async {
    final ctx = TestContext(tester, const {});
    ctx.services.preferences.zoom.value = zoom;
    await ctx.start(window: _window);
    return ctx;
  }

  testWidgets('the keys of a browser change the level, which shows for a moment and is kept', (tester) async {
    final ctx = await startAtDesk(tester);

    for (final (held, key, level) in const [
      (_control, _plus, 110),
      (_control, LogicalKeyboardKey.equal, 125),
      (_meta, LogicalKeyboardKey.numpadAdd, 150),
      (_control, _minus, 125),
      (_meta, LogicalKeyboardKey.numpadSubtract, 110),
      (_control, _minus, 100),
    ]) {
      await ctx.pressWith([held], key);

      expect(ctx.zoom, level);
      expect(find.text('$level%'), findsOneWidget);
      expect(find.textContaining('%'), findsOneWidget);
    }
    expect(DevicePreferences(ctx.platform.store).zoom.value, 100);

    await ctx.settle(signDuration * 1.1);
    expect(find.textContaining('%'), findsNothing);
    await ctx.finish();
  });

  testWidgets('from what suits the window they go a level up or down, and with 0 back to it', (tester) async {
    final ctx = await startAtDesk(tester, zoom: DisplayZoom.automatic);
    final text = find.text('Film 1').first;
    double height() => tester.getRect(text).height;
    final atFirst = height();

    for (final (key, level) in [(_plus, 150), (_zero, DisplayZoom.automatic), (_minus, 110)]) {
      await ctx.pressWith([_control], key);
      expect(ctx.zoom, level);
      expect(height() / atFirst, closeTo((level == DisplayZoom.automatic ? 125 : level) / 125, 0.03));
    }
    await ctx.pressWith([_control], _zero);

    expect(find.text(t('automatic')), findsOneWidget);
    expect(ctx.platform.store.values, isNot(contains('zoom')));
    await ctx.finish();
  });

  testWidgets('what someone chose stays the same in a larger window', (tester) async {
    final ctx = await startAtDesk(tester, zoom: 90);
    final before = tester.getRect(find.text('Film 1').first).height;

    tester.view.physicalSize = const Size(3840, 2160);
    await ctx.settle();

    expect(tester.getRect(find.text('Film 1').first).height, before);
    await ctx.finish();
  });

  testWidgets('the key for 0 counts where the digits need Shift', (tester) async {
    final ctx = await startAtDesk(tester);
    await ctx.pressWith([_control], _plus);

    await ctx.pressWith([_control], LogicalKeyboardKey.keyQ, physical: PhysicalKeyboardKey.digit0);

    expect(ctx.zoom, DisplayZoom.automatic);
    await ctx.finish();
  });

  testWidgets('go no further than there is room for, and say so', (tester) async {
    final ctx = await startAtDesk(tester);

    for (final (key, level) in const [(_plus, 300), (_minus, 60)]) {
      for (var i = 0; i < DisplayZoom.levels.length; i++) {
        await ctx.pressWith([_control], key);
      }
      expect(ctx.zoom, level);
      expect(find.text('$level%'), findsOneWidget);
    }
    await ctx.finish();
  });

  testWidgets('on a TV they change the level of whoever is watching', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    for (var i = 0; i < 5; i++) {
      await ctx.pressWith([_control], _plus);
    }

    expect(PersonPreferences(ctx.platform.store, 's1/u1').zoom.value, 125);
    expect(ctx.zoom, DisplayZoom.automatic);
    await ctx.finish();
  });

  testWidgets('without Ctrl, or with Alt as well, they are not for the level', (tester) async {
    final ctx = await startAtDesk(tester);

    await ctx.pressWith([], _plus);
    await ctx.pressWith([LogicalKeyboardKey.shiftLeft], _plus);
    await ctx.pressWith([_control, _alt], _plus);

    expect(ctx.zoom, 100);
    await ctx.finish();
  });

  testWidgets('while the key is held the level goes on, and nothing of it gets to the page', (tester) async {
    final seen = <KeyEvent>[];
    final ctx = await startAtDesk(tester);
    KeyEventResult note(FocusNode _, KeyEvent event) {
      seen.add(event);
      return KeyEventResult.ignored;
    }

    final focused = FocusManager.instance.primaryFocus!..onKeyEvent = note;
    await tester.sendKeyDownEvent(_control);
    await tester.sendKeyDownEvent(_minus);
    await tester.sendKeyRepeatEvent(_minus);
    expect(ctx.zoom, 80);

    await tester.sendKeyUpEvent(_control);
    await tester.sendKeyRepeatEvent(_minus);
    await tester.sendKeyUpEvent(_minus);

    expect(ctx.zoom, 80);
    expect(focused.hasPrimaryFocus, isTrue);
    expect(seen.map((event) => event.logicalKey).toSet(), {_control});
    await ctx.finish();
  });

  testWidgets('over a menu they leave it open, with the highlight where it was', (tester) async {
    final ctx = await startAtDesk(tester);
    await ctx.press([down]);
    await ctx.hold(select);
    await ctx.press([down, down]);
    final options = find.byWidgetPredicate((widget) => widget is OptionRow && widget.isFocused);
    final before = tester.widget<OptionRow>(options).option.label;

    await ctx.pressWith([_control], _plus);
    await ctx.settle();

    expect(ctx.zoom, 110);
    expect(tester.widget<OptionRow>(options).option.label, before);
    await ctx.finish();
  });

  testWidgets('over a video they show no controls, and it plays on', (tester) async {
    final ctx = await startAtDesk(tester);
    await ctx.play(newFilm(1));
    await ctx.settle(controlsTimeout);
    expect(find.byType(PlayerControls), findsNothing);
    final log = [...ctx.platform.player.sessions.single.log];

    await ctx.pressWith([_control], _minus);
    await ctx.pressWith([_control], _zero);

    expect(find.text(t('automatic')), findsOneWidget);
    expect(find.byType(PlayerControls), findsNothing);
    expect(ctx.platform.player.sessions.single.log, log);
    await ctx.finish();
  });

  testWidgets('where 0 and minus are for channel numbers, they still are without Ctrl', (tester) async {
    final ctx = await LiveTvServer(tester, channels: 200).open();
    final dial = ctx.session.dial;
    final zoom = ctx.session.preferences.zoom;

    await ctx.pressWith([_control], _minus);
    expect(dial.isOpen, isFalse);
    expect(zoom.value, 90);

    await ctx.press(digits('1'));
    await ctx.pressWith([_control], _zero);
    expect(dial.state.value!.text, '1');
    expect(zoom.value, 100);

    await ctx.press([_zero, _minus]);
    expect(dial.state.value!.text, '10-');
    expect(zoom.value, 100);
    await ctx.finish();
  });
}
