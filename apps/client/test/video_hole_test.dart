import 'package:client/platform/shared/video_hole.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('VideoHole says where it is, in points of the display, and only when that is somewhere else', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(1170, 2532);
    addTearDown(tester.view.reset);
    final (picture, shape) = (ValueNotifier<Size?>(null), ValueNotifier(PictureShape.fit));
    final frames = <Rect>[];
    Widget place(double height) => Align(
      alignment: Alignment.topCenter,
      child: Transform.scale(
        scale: 2,
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 195,
          height: height,
          child: VideoHole(picture: picture, shape: shape, onFrame: frames.add),
        ),
      ),
    );

    await tester.pumpWidget(place(100));
    expect(frames, [const Rect.fromLTWH(0, 0, 1170, 600)]);

    picture.value = const Size(1920, 1080);
    await tester.pump();
    expect(frames, hasLength(1));

    await tester.pumpWidget(place(422));
    expect(frames.last, const Rect.fromLTWH(0, 0, 1170, 2532));
  });
}
