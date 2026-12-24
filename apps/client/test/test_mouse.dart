import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// A mouse on the desk, for tests of what it does.
class TestMouse {
  TestMouse(this.ctx);

  final TestContext ctx;
  final _pointer = TestPointer(1, PointerDeviceKind.mouse);
  int _clicks = 1;

  WidgetTester get _tester => ctx.tester;

  /// The one a computer has, which would be null on a TV.
  bool get isShown => ctx.services.mouse!.isShown.value;

  Offset get place => _pointer.location!;

  /// What the pointer looks like now.
  MouseCursor get cursor => RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1)!;

  Future<void> moveTo(Offset place) async {
    if (_pointer.location == null) {
      await _tester.sendEventToBinding(_pointer.addPointer(location: Offset.zero));
    }
    await _tester.sendEventToBinding(_pointer.hover(place));
    await ctx.settle();
  }

  Future<void> pointAt(Finder what) => moveTo(_tester.getCenter(what.first));

  /// Clicks where it is, twice for a double click.
  Future<void> press({int button = kPrimaryButton, int times = 1}) async {
    for (var i = 0; i < times; i++) {
      // Every click has a number of its own, as from a real mouse. What sees them goes by that.
      final click = TestPointer(++_clicks, PointerDeviceKind.mouse);
      await _tester.pump(const Duration(milliseconds: 60));
      await _tester.sendEventToBinding(click.down(_pointer.location!, buttons: button));
      await _tester.sendEventToBinding(click.up());
    }
    await ctx.settleMessages();
    await ctx.settle();
  }

  Future<void> click(Finder what, {int button = kPrimaryButton}) async {
    await pointAt(what);
    await press(button: button);
  }

  /// Presses at [place], and leaves it to the caller where that goes and when it ends.
  Future<TestHand> hold(Offset place) async {
    await moveTo(place);
    final hand = TestHand._(ctx, TestPointer(++_clicks, PointerDeviceKind.mouse));
    await _tester.sendEventToBinding(hand._pointer.down(place));
    await _tester.pump();
    return hand;
  }

  Future<void> drag(Finder what, {required Offset by}) async {
    await pointAt(what);
    final hand = TestPointer(++_clicks, PointerDeviceKind.mouse);
    await _tester.sendEventToBinding(hand.down(_pointer.location!));
    for (var i = 1; i <= 4; i++) {
      await _tester.sendEventToBinding(hand.move(_pointer.location! + by * (i / 4)));
      await _tester.pump();
    }
    await _tester.sendEventToBinding(hand.up());
    await ctx.settle();
  }

  /// Turns the wheel where it is, one notch at a time.
  Future<void> scroll(double distance, {Axis axis = Axis.vertical}) async {
    const notch = 53.0;
    for (var left = distance.abs(); left > 0; left -= notch) {
      final step = distance.sign * (left < notch ? left : notch);
      await _tester.sendEventToBinding(_pointer.scroll(axis == Axis.vertical ? Offset(0, step) : Offset(step, 0)));
      await _tester.pump();
    }
    await ctx.settle();
  }
}

/// Two fingers on a touchpad, with the pointer at [place].
Future<void> pan(TestContext ctx, Offset place, {required Offset by}) async {
  final fingers = TestPointer(90, PointerDeviceKind.trackpad);
  await ctx.tester.sendEventToBinding(fingers.panZoomStart(place));
  for (var i = 1; i <= 4; i++) {
    await ctx.tester.sendEventToBinding(fingers.panZoomUpdate(place, pan: by * (i / 4)));
    await ctx.tester.pump();
  }
  await ctx.tester.sendEventToBinding(fingers.panZoomEnd());
  await ctx.settle();
}

/// A mouse with its button down.
class TestHand {
  TestHand._(this._ctx, this._pointer);

  final TestContext _ctx;
  final TestPointer _pointer;

  /// Where it matters how fast that is, [at] says when.
  Future<void> moveTo(Offset place, {Duration at = Duration.zero}) async {
    await _ctx.tester.sendEventToBinding(_pointer.move(place, timeStamp: at));
    await _ctx.tester.pump();
  }

  Future<void> release({Duration at = Duration.zero}) async {
    await _ctx.tester.sendEventToBinding(_pointer.up(timeStamp: at));
    await _ctx.settle();
  }
}
