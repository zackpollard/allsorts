import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  late DateTime now;
  late PositionClock sut;

  void pass(int milliseconds) => now = now.add(Duration(milliseconds: milliseconds));
  void follow(int milliseconds, {double pace = 1}) => sut.follow(Duration(milliseconds: milliseconds), pace: pace);
  int read() => sut.position.inMilliseconds;

  setUp(() {
    now = DateTime(2026);
    sut = PositionClock(() => now);
  });

  test('stands still until something plays', () {
    pass(1000);

    expect((read(), sut.pace), (0, 0));
  });

  test('goes on between two words of the player', () {
    follow(5000);
    pass(300);

    expect(read(), 5300);
  });

  test('goes as fast as the video', () {
    follow(5000, pace: 2);
    pass(300);

    expect(read(), 5600);
  });

  test('stops with the video, where it was', () {
    follow(5000);
    pass(300);
    follow(5000, pace: 0);
    pass(300);

    expect(read(), 5300);
  });

  test('comes round to what the player says without a jump', () {
    follow(5000);
    pass(500);
    follow(5400);
    expect(read(), 5500);
    pass(1000);

    expect(read(), inExclusiveRange(6440, 6460));
  });

  test('jumps when the video does', () {
    follow(5000);
    pass(500);
    follow(60000);

    expect(read(), 60000);
  });

  test('does not run on for ever when the player says nothing', () {
    follow(5000);
    pass(60000);

    expect(read(), 7000);
  });
}
