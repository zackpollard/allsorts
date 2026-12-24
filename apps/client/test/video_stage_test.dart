import 'package:client/screens/player/video_stage.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (name, size, top, form) in [
    ('a phone held upright', const Size(390, 844), 47.0, ControlsForm.below),
    ('a small one', const Size(360, 640), 24.0, ControlsForm.below),
    ('a phone on its side', const Size(844, 390), 0.0, ControlsForm.over),
    ('a tablet held upright', const Size(820, 1180), 24.0, ControlsForm.below),
    ('a tablet on its side', const Size(1180, 820), 24.0, ControlsForm.over),
    ('half of a tablet', const Size(585, 820), 24.0, ControlsForm.below),
    ('a phone that is unfolded', const Size(852, 883), 30.0, ControlsForm.below),
    ('a high zoom level', const Size(260, 440), 31.0, ControlsForm.over),
  ]) {
    test('$name has the controls ${form.name}', () {
      final stage = VideoStage.on(size, top: top, isTouched: true);
      expect(stage.form, form);
      expect(
        stage.picture,
        form == ControlsForm.below ? Offset(0, top) & Size(size.width, size.width * 9 / 16) : Offset.zero & size,
      );
      expect(stage.rest.height, form == ControlsForm.below ? size.height - stage.picture.bottom : 0);
    });
  }

  for (final (name, size, isSmall, form) in [
    ('a narrow window', const Size(480, 700), true, ControlsForm.below),
    ('a large one that is high', const Size(1000, 1000), false, ControlsForm.bar),
    ('one like a TV', const Size(1280, 720), false, ControlsForm.bar),
  ]) {
    test('at a desk $name has the controls ${form.name}', () {
      expect(VideoStage.on(size, isSmall: isSmall, isTouched: false).form, form);
    });
  }

  test('fills the page when asked to', () {
    const page = Size(820, 1180);
    final stage = VideoStage.on(page, top: 24, isFilled: true, isTouched: true);
    expect(stage.form, ControlsForm.over);
    expect(stage.picture, Offset.zero & page);
  });

  for (final (name, aspect, height) in [
    ('a wide film leaves the controls where they are', 2.39, 219.375),
    ('an old programme is higher', 4 / 3, 292.5),
  ]) {
    test(name, () {
      final stage = VideoStage.on(const Size(390, 844), top: 47, aspect: aspect, isTouched: true);
      expect(stage.picture, Rect.fromLTWH(0, 47, 390, height));
    });
  }

  test('an upright video leaves no room below it on a phone', () {
    expect(VideoStage.on(const Size(390, 844), top: 47, aspect: 9 / 16, isTouched: true).form, ControlsForm.over);
  });

  test('keeps clear of a fold across the page', () {
    final stage = VideoStage.on(
      const Size(852, 883),
      top: 30,
      hinge: const Rect.fromLTWH(0, 430, 852, 20),
      isTouched: true,
    );
    expect(stage.picture, const Rect.fromLTRB(0, 30, 852, 430));
    expect(stage.rest, const Rect.fromLTRB(0, 450, 852, 883));
  });

  test('takes no notice of a fold from top to bottom', () {
    const page = Size(700, 1100);
    final stage = VideoStage.on(page, hinge: const Rect.fromLTWH(340, 0, 20, 1100), isTouched: true);
    expect(stage.picture, Offset.zero & const Size(700, 393.75));
  });
}
