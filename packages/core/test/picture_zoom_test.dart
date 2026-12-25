import 'package:core/core.dart';
import 'package:test/test.dart';

PictureZoom newZoom(double width, double height) =>
    PictureZoom(pictureWidth: width, pictureHeight: height, screenWidth: 1600, screenHeight: 900);

void main() {
  test('starts with the whole picture in the middle', () {
    final sut = newZoom(4000, 3000);

    expect((sut.isClose, sut.scale, sut.offset), (false, 1.0, (x: 0.0, y: 0.0)));
  });

  for (final (name, width, height, scale) in [
    ('photo', 4000.0, 3000.0, 2.0),
    ('picture held upright, which first fills the screen', 800.0, 1800.0, 4.0),
    ('panorama, which first fills the screen', 6400.0, 900.0, 4.0),
  ]) {
    test('comes closer to a $name in two steps, then shows all of it', () {
      final first = newZoom(width, height).closer();
      final second = first.closer();

      expect(first.scale, scale);
      expect(second.scale, scale * 2);
      expect(second.closer().isClose, isFalse);
    });
  }

  test('moves to the edges of the picture and no further', () {
    // 1600 x 900 at twice the size leaves half a screen on every side.
    var sut = newZoom(1600, 900).closer();

    sut = sut.move(right: 1);
    expect(sut.offset.x, closeTo(-1 / 3, 1e-9));
    expect(sut.offset.y, 0);
    for (var i = 0; i < 5; i++) {
      sut = sut.move(right: 1, down: -1);
    }

    expect(sut.offset, (x: -0.5, y: 0.5));
  });

  test('stays in the middle where the picture is smaller than the screen', () {
    final sut = newZoom(450, 900).closer().move(right: 1);

    // It fills the screen from side to side and has nothing more to show there.
    expect(sut.offset.x, 0);
    expect(sut.move(down: 1).offset.y, lessThan(0));
  });

  test('can begin at the top, and keeps its place when coming closer', () {
    final top = newZoom(600, 900).closer(y: -1);
    final closer = top.closer();

    expect(top.offset.y, greaterThan(0));
    expect((closer.x, closer.y), (0, -1));
    expect((closer.reset().x, closer.reset().y), (0, 0));
  });

  group('under fingers', () {
    test('grows by any amount around what lies between them', () {
      // A point a quarter of the screen from the middle stays below the finger.
      final sut = newZoom(1600, 900).by(2, right: 400, down: 0);

      expect(sut.scale, 2);
      expect(sut.offset.x * 1600, closeTo(-400, 1e-9));
      expect(sut.offset.y, 0);
    });

    test('grows no further than two steps, and gets no smaller than all of it', () {
      final sut = newZoom(1600, 900);

      expect(sut.by(100, right: 0, down: 0).scale, 4);
      expect(sut.by(3, right: 300, down: 0).by(0.1, right: 0, down: 0).isClose, isFalse);
      expect(sut.by(3, right: 300, down: 0).by(0.1, right: 0, down: 0).offset, (x: 0.0, y: 0.0));
    });

    test('goes along with a finger to its edges', () {
      final sut = newZoom(1600, 900).closer().pull(right: 100, down: -50);

      expect(sut.offset, (x: 100 / 1600, y: -50 / 900));
      expect(sut.pull(right: 9999).offset.x, 0.5);
    });

    test('says whether there is more of it on a side', () {
      final sut = newZoom(1600, 900).closer();

      expect((sut.canPull(isRight: true), sut.canPull(isRight: false)), (true, true));
      final atItsLeft = sut.pull(right: 9999);
      expect((atItsLeft.canPull(isRight: true), atItsLeft.canPull(isRight: false)), (false, true));
      expect(newZoom(1600, 900).canPull(isRight: true), isFalse);
      // Upright on a wide screen, so there is nothing at its sides at first.
      expect(newZoom(450, 900).by(1.5, right: 0, down: 0).canPull(isRight: true), isFalse);
    });

    test('comes close to where it was touched twice, and back', () {
      final sut = newZoom(1600, 900).toggle(right: 200, down: 100);

      expect(sut.scale, 2);
      expect(sut.offset.x * 1600, closeTo(-200, 1e-9));
      expect(sut.offset.y * 900, closeTo(-100, 1e-9));
      expect(sut.toggle(right: 0, down: 0).isClose, isFalse);
      expect(newZoom(1600, 900).by(1.3, right: 0, down: 0).closer().scale, 2);
    });

    test('shows the same part on a screen that was turned', () {
      final sut = newZoom(1600, 900).closer().pull(right: 9999).turned(screenWidth: 900, screenHeight: 1600);

      expect((sut.scale, sut.x), (2, -1));
      expect(sut.offset.x, 0.5);
    });
  });
}
