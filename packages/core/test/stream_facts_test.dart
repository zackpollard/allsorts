import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  group('the lines of a screen that a picture fills', () {
    for (final (width, height, lines) in const [
      (1920, 1080, 1080),
      // Films are cropped, and servers round to whole blocks.
      (1920, 804, 1080),
      (3840, 1608, 2160),
      (1278, 536, 720),
      (1440, 1080, 1080),
      (1080, 1920, 1080),
      // Not every server knows the steps.
      (960, 402, 540),
      (720, 576, 576),
      (null, null, null),
    ]) {
      test('are $lines of $width by $height', () => expect(StreamFacts(width: width, height: height).lines, lines));
    }
  });
}
