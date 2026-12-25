import 'package:client/components/pressable.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fingers on the glass, with real gestures. What the app does after one is up to the caller to wait for.
class Fingers {
  const Fingers(this.tester);

  static const _steps = 10;

  final WidgetTester tester;

  Future<void> tap(Offset place) async => (await touch(place)).up();

  /// Stays there for long enough to count as holding.
  Future<void> hold(Offset place) async {
    final finger = await touch(place);
    await tester.pump(kLongPressTimeout + kPressTimeout);
    await finger.up();
  }

  /// Slowly, and lets go at rest, so that nothing moves on after it. Before that comes [meanwhile].
  Future<void> pull(Offset from, Offset to, {Future<void> Function()? meanwhile}) =>
      _move([(from, to)], step: const Duration(milliseconds: 40), rests: true, meanwhile: meanwhile);

  /// Quickly, and lets go on the way.
  Future<void> throwAcross(Offset from, Offset to) => _move([(from, to)], step: const Duration(milliseconds: 8));

  /// Two of them around [middle] go apart, or together where [scale] is less than 1.
  Future<void> pinch(Offset middle, {required double scale}) {
    const reach = Offset(60, 0);
    return _move(
      [
        for (final side in [reach, -reach]) (middle + side, middle + side * scale),
      ],
      step: const Duration(milliseconds: 20),
      rests: true,
    );
  }

  /// Leaves it to the caller where the finger goes and when it is lifted. As devices tell of it, every one that comes down
  /// is a new one.
  Future<TestGesture> touch(Offset place) async {
    final finger = await tester.createGesture();
    await finger.addPointer(location: place);
    await finger.down(place);
    return finger;
  }

  Future<void> _move(
    List<(Offset, Offset)> ways, {
    required Duration step,
    bool rests = false,
    Future<void> Function()? meanwhile,
  }) async {
    final fingers = [for (final (from, _) in ways) await touch(from)];
    var time = Duration.zero;
    for (var i = 1; i <= _steps; i++) {
      time += step;
      for (final (index, (from, to)) in ways.indexed) {
        await fingers[index].moveTo(Offset.lerp(from, to, i / _steps)!, timeStamp: time);
      }
      await tester.pump(step);
    }
    if (rests) {
      time += const Duration(milliseconds: 200);
      await tester.pump(const Duration(milliseconds: 200));
    }
    await meanwhile?.call();
    for (final finger in fingers) {
      await finger.up(timeStamp: time);
    }
  }
}

/// What the device is asked to make felt from now on.
List<Object?> feel(WidgetTester tester) {
  final felt = <Object?>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        felt.add(call.arguments);
      }
      return null;
    });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return felt;
}

/// How large anything has to be for a finger, each way.
const _target = 48.0;

/// Everything that can be pressed on the screen has room for a finger, whatever is around or over it. What is only half
/// in sight at the end of a list is left out, and so is what [except] finds.
void expectTargets(WidgetTester tester, {Finder? except}) {
  final excepted = {...?except?.evaluate().map((element) => element.renderObject)};
  final small = [
    for (final element in find.byWidgetPredicate((widget) => widget is Pressable && widget.onPress != null).evaluate())
      if (element.renderObject case final RenderBox box when !excepted.contains(box) && _isWhole(tester, element, box))
        if (_describeSmall(tester, box) case final String size) '${_nameOf(element)}: $size',
  ];
  expect(small, isEmpty, reason: 'Too small for a finger');
}

Rect _placeOf(RenderBox box) => MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);

/// Whether all of it is in sight.
bool _isWhole(WidgetTester tester, Element element, RenderBox box) {
  var seen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
  element.visitAncestorElements((around) {
    if (around.widget is Scrollable) {
      seen = seen.intersect(_placeOf(around.renderObject! as RenderBox));
    }
    return true;
  });
  final place = _placeOf(box);
  return seen.inflate(0.5).expandToInclude(place) == seen.inflate(0.5);
}

/// Null when it is large enough. Tries where presses go rather than measure, because something may lie over a part of it,
/// or it may take presses from beyond what is drawn.
String? _describeSmall(WidgetTester tester, RenderBox box) {
  final middle = _placeOf(box).center;
  bool isHit(Offset place) => tester.hitTestOnBinding(place).path.any((entry) => entry.target == box);
  if (!isHit(middle)) {
    // Something else is in front of all of it, such as a menu.
    return null;
  }

  double reach(Offset direction) {
    var distance = 0.0;
    while (distance < _target && isHit(middle + direction * (distance + 1))) {
      distance++;
    }
    return distance;
  }

  final width = reach(const Offset(1, 0)) + reach(const Offset(-1, 0)) + 1;
  final height = reach(const Offset(0, 1)) + reach(const Offset(0, -1)) + 1;
  return width >= _target && height >= _target ? null : '${width.round()} x ${height.round()} at $middle';
}

String _nameOf(Element element) {
  final texts = find.descendant(
    of: find.byElementPredicate((other) => other == element),
    matching: find.byType(RichText),
  );
  return texts.evaluate().map((text) => (text.widget as RichText).text.toPlainText()).join(' ').trim();
}
