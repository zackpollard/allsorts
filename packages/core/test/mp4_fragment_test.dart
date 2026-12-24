import 'package:core/src/downloads/mp4/mp4_boxes.dart';
import 'package:core/src/downloads/mp4/mp4_fragment.dart';
import 'package:test/test.dart';

/// So many units between two pictures.
const _length = 10;

/// The shifts as they are read of a piece whose pictures are shown at these places, in the order they are decoded in.
/// Null is what the server has lost, and [lost] is what it says instead.
List<int> _readShifts(List<int?> places, {required int delay, int lost = 0}) {
  Mp4Box box(String type, List<int> values, {int flags = 0}) => readBoxes(
    writeBox(type, (box) {
      box
        ..addVersion(0, flags)
        ..addAll32(values);
    }),
  ).single;
  final track = Mp4Track(
    box: box('trak', const []),
    id: 1,
    timescale: 100,
    isVideo: true,
    delay: delay * _length,
    defaults: (duration: _length, size: 5, flags: 0),
  );
  final moof = readBoxes(
    writeBox('moof', (moof) {
      moof
        ..addBytes(box('mfhd', [1]).bytes)
        ..addBytes(
          writeBox('traf', (traf) {
            traf
              ..addBytes(box('tfhd', [1]).bytes)
              ..addBytes(box('tfdt', [1000]).bytes)
              ..addBytes(
                box('trun', [
                  places.length,
                  0,
                  for (final (index, place) in places.indexed) place == null ? lost : (place - index) * _length,
                ], flags: 0x801).bytes,
              );
          }),
        );
    }),
  ).single;
  final [run] = readFragment(moof, [track]).runs;
  expect(run.start, 1000);
  return [for (final (index, shift) in run.shifts.indexed) shift + index * _length];
}

void main() {
  for (final (name, places, delay) in [
    ('without others between', [0, 1, 2, 3, 4], 0),
    ('at the start of all that needs it', [2, 6, 4, 3, 5, 10, 8, 7, 9], 2),
    ('after some that also need what came before', [5, 3, 2, 4, 9, 7, 6, 8], 2),
    ('after one', [2, 1, 4, 3, 6, 5], 1),
    ('before a pause', [1, 9, 12, 10, 11], 1),
    ('after some, where the video itself began in the middle', [2, 6, 4, 3, 5, 10, 8, 7, 9], 5),
    ('that is the only one', [2], 2),
  ]) {
    test('the first picture stays where it is: $name', () {
      expect(_readShifts(places, delay: delay), [for (final place in places) place * _length]);
    });

    test('the first picture is put back where it was: $name', () {
      final expected = [for (final place in places) place * _length];
      for (final lost in [0, delay * _length]) {
        final shifts = _readShifts([null, ...places.skip(1)], delay: delay, lost: lost);
        expect(shifts, places.length == 1 ? [lost] : expected, reason: 'the server says $lost');
      }
    });
  }

  test('a missing picture far behind has nothing to do with it', () {
    final places = [for (var i = 0; i < 40; i++) i < 30 ? i + 1 : i + 3];
    expect(_readShifts([null, ...places.skip(1)], delay: 4).first, 10);
  });
}
