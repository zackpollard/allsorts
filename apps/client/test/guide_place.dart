import 'package:client/screens/live_tv/guide_painter.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where things are in the guide, which draws all of its programmes itself.
class GuideOnScreen {
  const GuideOnScreen(this.tester);

  final WidgetTester tester;

  static final finder = find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is GuidePainter);

  GuidePainter get painter => tester.widget<CustomPaint>(finder).painter! as GuidePainter;

  Rect get place => tester.getRect(finder);

  /// The first channel in view and the time at the left, wherever between two of them that is.
  GuideWindow get view => painter.view.at;

  bool get isAtMark => view.row % 1 == 0 && view.time % guideStep.inMilliseconds == 0;

  /// In the middle of its row, on [channel] counted from 1.
  Offset at(int channel, DateTime time) => Offset(
    place.left + (time.millisecondsSinceEpoch - view.time) / painter.scene.span * place.width,
    place.top + (channel - 0.5 - view.row) * GuideMetrics.rowHeight,
  );
}
