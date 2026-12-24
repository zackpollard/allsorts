import 'package:core/core.dart';
import 'package:core/src/downloads/piece_list.dart';
import 'package:test/test.dart';

void main() {
  final address = Uri.parse('http://server/Videos/1/main.m3u8?a=b');

  PieceList newList(List<int> seconds, {bool isWhole = true, Uri? of}) => PieceList.read(
    [
      '#EXTM3U',
      '#EXT-X-MAP:URI="hls1/main/-1.mp4?a=b"',
      for (final (index, length) in seconds.indexed) ...['#EXTINF:$length.000000, nodesc', 'hls1/main/$index.mp4?a=b'],
      if (isWhole) '#EXT-X-ENDLIST',
    ].join('\r\n'),
    of: of ?? address,
  );

  test('knows its head and its pieces', () {
    final sut = newList([6, 4, 5]);
    expect(sut.head, Uri.parse('http://server/Videos/1/hls1/main/-1.mp4?a=b'));
    expect(sut.count, 3);
    expect(sut.length, const Duration(seconds: 15));
    expect(sut[1], Uri.parse('http://server/Videos/1/hls1/main/1.mp4?a=b'));
  });

  test('has pieces behind its last one, which begin there', () {
    final sut = newList([6, 4, 5]);
    expect(sut[13], Uri.parse('http://server/Videos/1/hls1/main/13.mp4?a=b'));
    expect(sut.startOf(13), const Duration(seconds: 10));
  });

  group('of a video of 15 seconds goes on', () {
    final growing = Uri.parse('http://server/Videos/1/live.m3u8');
    bool isMore(PieceList sut, int index, {int first = 0, int end = 12000}) => sut.goesOn(
      index,
      first: first,
      end: Duration(milliseconds: end),
    );

    test('for as long as something is missing in it', () {
      final sut = newList([6, 4, 5]);
      expect(isMore(sut, 2), isTrue);
      expect(isMore(sut, 2, end: 14981), isFalse);
      expect(isMore(sut, 2, end: 14980), isFalse);
      expect(isMore(sut, 2, end: 14979), isTrue);
      expect(isMore(sut, 3), isFalse);
    });

    test('behind its last piece once the server has begun anew', () {
      expect(isMore(newList([6, 4, 5]), 3, first: 1), isTrue);
      expect(isMore(newList([6, 4, 5]), 3, first: 1, end: 15000), isFalse);
      expect(isMore(newList([6, 4, 5], of: growing), 3, first: 1), isFalse);
    });

    test('while the server adds to it, whatever is there', () {
      expect(isMore(newList([6, 4, 5], isWhole: false, of: growing), 3, end: 15000), isTrue);
    });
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
