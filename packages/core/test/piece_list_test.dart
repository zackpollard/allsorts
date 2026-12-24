import 'package:core/core.dart';
import 'package:core/src/downloads/piece_list.dart';
import 'package:test/test.dart';

void main() {
  final address = Uri.parse('http://server/Videos/1/main.m3u8?a=b');

  PieceList newList(List<int> seconds) => PieceList.read(
    [
      '#EXTM3U',
      '#EXT-X-MAP:URI="hls1/main/-1.mp4?a=b"',
      for (final (index, length) in seconds.indexed) ...['#EXTINF:$length.000000, nodesc', 'hls1/main/$index.mp4?a=b'],
      '#EXT-X-ENDLIST',
    ].join('\r\n'),
    of: address,
  );

  test('knows its head and its pieces', () {
    final sut = newList([6, 4, 5]);
    expect(sut.head, Uri.parse('http://server/Videos/1/hls1/main/-1.mp4?a=b'));
    expect(sut.count, 3);
    expect(sut.length, const Duration(seconds: 15));
    expect(sut[1], Uri.parse('http://server/Videos/1/hls1/main/1.mp4?a=b'));
  });

  test('goes on behind its last piece once the server has begun anew', () {
    final sut = newList([6, 4, 5]);
    expect(sut.mayHave(2, first: 0), isTrue);
    expect(sut.mayHave(3, first: 0), isFalse);
    expect(sut.mayHave(3, first: 1), isTrue);
    expect(sut[13], Uri.parse('http://server/Videos/1/hls1/main/13.mp4?a=b'));
    expect(sut.startOf(13), const Duration(seconds: 10));
  });

  for (final (what, text) in [
    ('nothing', ''),
    ('words', 'Error processing request.'),
    ('pieces that are no MP4', '#EXTINF:3,\nhls1/main/0.ts'),
    ('a head alone', '#EXT-X-MAP:URI="hls1/main/-1.mp4"'),
  ]) {
    test('is none with $what', () {
      expect(() => PieceList.read(text, of: address), throwsFormatException);
    });
  }

  group('to go on from a moment', () {
    final sut = newList([6, 6, 6, 6, 6]);

    for (final (moment, back, index) in [
      (Duration.zero, 0, 0),
      (const Duration(seconds: 6), 0, 0),
      (const Duration(seconds: 6) + pictureOverlap, 0, 1),
      (const Duration(seconds: 18), 0, 2),
      (const Duration(seconds: 18), 1, 1),
      (const Duration(seconds: 18), 8, 0),
      // Not one that the server would leave out.
      (const Duration(seconds: 30), 0, 4),
      (const Duration(seconds: 99), 0, 4),
    ]) {
      test('at $moment and $back further back it is $index', () {
        expect(sut.findBefore(moment, back: back), index);
      });
    }

    test('it is never one close to the end', () {
      expect(newList([6, 6, 6, 2]).findBefore(const Duration(seconds: 20)), 2);
    });
  });
}
