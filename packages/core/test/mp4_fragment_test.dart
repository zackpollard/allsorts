import 'package:core/src/downloads/mp4/mp4_boxes.dart';
import 'package:core/src/downloads/mp4/mp4_fragment.dart';
import 'package:test/test.dart';

/// When the pictures of a piece are shown, as it is read. They were shown at [places], in the order they are decoded in,
/// which happens at the times [decodedAt].
///
/// Null is what the server has lost, and [lost] is what it says instead.
List<int> _readPlaces(List<int?> places, {required List<int> decodedAt, int lost = 0}) {
  const start = 1000;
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
    delay: 20,
    defaults: (duration: 0, size: 5, flags: 0),
  );
  final ends = [...decodedAt.skip(1), decodedAt.last + 1];
  final moof = readBoxes(
    writeBox('moof', (moof) {
      moof
        ..addBytes(box('mfhd', [1]).bytes)
        ..addBytes(
          writeBox('traf', (traf) {
            traf
              ..addBytes(box('tfhd', [1]).bytes)
              ..addBytes(box('tfdt', [start]).bytes)
              ..addBytes(
                box('trun', [
                  places.length,
                  0,
                  for (final (index, place) in places.indexed) ...[
                    ends[index] - decodedAt[index],
                    place == null ? lost : place - decodedAt[index],
                  ],
                ], flags: 0x901).bytes,
              );
          }),
        );
    }),
  ).single;
  final [run] = readFragment(moof, [track]).runs;
  expect(run.start, start);
  return [for (final (index, shift) in run.shifts.indexed) run.timeOf(index) + shift - start];
}

void main() {
  for (final (name, places, before) in [
    ('without others between', [0, 10, 20, 30, 40], <int>[]),
    ('at the start of all that needs it', [20, 60, 40, 30, 50, 100, 80, 70, 90], [0, 10]),
    ('after some that also need what came before', [50, 30, 20, 40, 90, 70, 60, 80], [0, 10]),
    ('after one', [20, 10, 40, 30, 60, 50], [0]),
    ('before a pause', [10, 90, 120, 100, 110], [0]),
    ('far before a pause', [for (var i = 1; i < 40; i++) i < 30 ? 10 * i : 10 * i + 20], [0]),
    ('where it becomes slower', [50, 170, 110, 80, 140], [0, 10]),
    ('where it becomes faster', [70, 90, 80, 110, 100], [0, 30]),
  ]) {
    final decodedAt = [
      ...before,
      ...[...places]..sort(),
    ].take(places.length).toList();

    test('the first picture stays where it is: $name', () {
      expect(_readPlaces(places, decodedAt: decodedAt), places);
    });

    test('the first picture is put back where it was: $name', () {
      for (final lost in [0, 10, 20]) {
        final read = _readPlaces([null, ...places.skip(1)], decodedAt: decodedAt, lost: lost);
        expect(read, places, reason: 'the server says $lost');
      }
    });
  }

  for (final (name, places) in [
    ('alone', [20]),
    ('one of so few that nobody can tell', [20, 30]),
  ]) {
    test('the first picture stays where the server says when it is $name', () {
      final read = _readPlaces([null, ...places.skip(1)], decodedAt: [0, 10].take(places.length).toList(), lost: 15);
      expect(read, [15, ...places.skip(1)]);
    });
  }
}
