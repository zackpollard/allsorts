import 'package:core/core.dart';
import 'package:test/test.dart';

/// A list like the server's, with pieces of the given seconds.
String newList(List<double> seconds, {bool isComplete = false}) => [
  '#EXTM3U',
  '#EXT-X-VERSION:3',
  '#EXT-X-TARGETDURATION:${seconds.isEmpty ? 3 : seconds.reduce((a, b) => a > b ? a : b).ceil()}',
  '#EXT-X-MEDIA-SEQUENCE:0',
  '#EXT-X-PLAYLIST-TYPE:EVENT',
  for (final (index, length) in seconds.indexed) ...['#EXTINF:${length.toStringAsFixed(6)},', 'hls/x/x$index.ts'],
  if (isComplete) '#EXT-X-ENDLIST',
  '',
].join('\n');

void main() {
  GrowingList newSut(List<double> seconds, {bool isComplete = false}) =>
      GrowingList(Uri.parse('http://server/videos/c1/live.m3u8?ApiKey=token'))
        ..read(newList(seconds, isComplete: isComplete));

  for (final (name, path, hasLength, list) in [
    ('of a film', '/videos/a/master.m3u8', true, '/videos/a/main.m3u8'),
    ('of what is still being made', '/videos/a/master.m3u8', false, '/videos/a/live.m3u8'),
    ('nowhere but in the file of a whole one', '/Videos/a/stream.mp4', false, '/Videos/a/stream.mp4'),
  ]) {
    test('knows where the pieces are $name without asking', () {
      final sut = skipVersions(Uri.parse('http://server$path?Tag=a%2Fb&ApiKey=secret'), hasLength: hasLength);

      expect('$sut', 'http://server$list?Tag=a%2Fb&ApiKey=secret');
    });
  }

  group('a whole list', () {
    final here = Uri.parse('http://server/base/videos/a/main.m3u8?Bitrate=3&Session=one&ApiKey=secret');
    final there = Uri.parse('http://server/base/videos/a/main.m3u8?Bitrate=8&Session=two&ApiKey=secret');
    String newText(Uri uri) => [
      '#EXTM3U',
      '#EXT-X-MAP:URI="hls1/main/-1.mp4?${uri.query}&runtimeTicks=0"',
      for (var piece = 0; piece < 2; piece++) ...[
        '#EXTINF:3.000000, nodesc',
        'hls1/main/$piece.mp4?${uri.query}&runtimeTicks=${piece * 30000000}',
      ],
      '#EXT-X-ENDLIST',
      '',
    ].join('\n');

    test('says where its pieces are, wherever it is read', () {
      final sut = WholeList(newText(here), of: here);

      final elsewhere = readPieces(sut.text, of: Uri.parse('http://127.0.0.1:1/2.m3u8'));
      expect(
        '${elsewhere.last.uri}',
        'http://server/base/videos/a/hls1/main/1.mp4?${here.query}&runtimeTicks=30000000',
      );
      expect(elsewhere.last.start, const Duration(seconds: 3));
      expect(sut.text, contains('#EXT-X-MAP:URI="http://server/base/videos/a/hls1/main/-1.mp4?${here.query}'));
      expect(isWholeList(sut.text), isTrue);
    });

    test('knows the one of another quality, to the letter', () {
      final other = WholeList(newText(here), of: here).findOther(of: there)!;

      expect(other.text, WholeList(newText(there), of: there).text);
      expect(other.pieces.last.uri.queryParameters['Session'], 'two');
      expect(other.findOther(of: here)!.text, WholeList(newText(here), of: here).text);
    });

    test('knows no other where the pieces are asked for in a way of their own, or of another video', () {
      final sut = WholeList(newText(here), of: here);

      expect(sut.findOther(of: Uri.parse('http://server/base/videos/b/main.m3u8?Session=two')), isNull);
      expect(WholeList(newList([3, 3]), of: here).findOther(of: there), isNull);
    });
  });

  group('a whole list for a player', () {
    final sut = WholeList(
      [
        '#EXTM3U',
        '#EXT-X-MAP:URI="a.mp4"',
        '#EXTINF:3.0,',
        '0.ts',
        '#EXTINF:3.0,',
        '1.ts',
        '#EXTINF:2.0,',
        '2.ts',
        '#EXT-X-ENDLIST',
      ].join('\n'),
      of: Uri.parse('http://server/a/main.m3u8'),
    );

    test('is what the server says when nothing else is wanted', () => expect(sut.write(), sut.text));

    test('begins with the piece that is on at a moment, as if the video did', () {
      expect(sut.write(from: const Duration(seconds: 4)).split('\n'), [
        '#EXTM3U',
        '#EXT-X-MAP:URI="http://server/a/a.mp4"',
        '#EXTINF:3.0,',
        'http://server/a/1.ts',
        '#EXTINF:2.0,',
        'http://server/a/2.ts',
        '#EXT-X-ENDLIST',
      ]);
    });

    test('names other addresses for some', () {
      final text = sut.write(instead: {Uri.parse('http://server/a/1.ts'): Uri.parse('http://here/x.ts')});

      expect(text, stringContainsInOrder(['http://server/a/0.ts', 'http://here/x.ts', 'http://server/a/2.ts']));
    });

    test('knows which piece is on', () {
      expect(
        [
          for (final second in [0, 2, 3, 7, 60]) sut.indexAt(Duration(seconds: second)),
        ],
        [0, 0, 1, 2, 2],
      );
      expect(WholeList('#EXTM3U', of: Uri.parse('http://server/a')).pieceAt(Duration.zero), isNull);
    });
  });

  test('knows how much there is', () {
    final sut = newSut([3, 3.5, 2]);

    expect(sut.length, const Duration(milliseconds: 8500));
    expect((sut.count, sut.isComplete), (3, false));
    expect(sut.startOf(2), const Duration(milliseconds: 6500));
  });

  test('picks up what was added, and that nothing more comes', () {
    final sut = newSut([3, 3])..read(newList([3, 3, 4, 1], isComplete: true));

    expect(sut.length, const Duration(seconds: 11));
    expect((sut.count, sut.isComplete), (4, true));
  });

  test('goes on from where it ended, without reading everything again', () {
    final sut = newSut([3, 3]);
    final (:file, :from) = sut.rest!;
    final whole = newList([3, 3, 4], isComplete: true);

    final rest = whole.substring(from);
    expect(file, Uri.parse('http://server/videos/c1/hls/x/x.m3u8'));
    expect((sut.isRest(rest), sut.isRest(whole)), (true, false));
    sut.read(rest, from: from);

    expect((sut.count, sut.length, sut.isComplete), (3, const Duration(seconds: 10), true));
    expect(sut.longest, const Duration(seconds: 4));
    expect((sut.weight, sut.lastWeight), (whole.length, rest.length));
    expect(sut.rest!.from, whole.indexOf('hls/x/x2.ts'));
    expect(newSut(const []).rest, isNull);
  });

  test('is not confused by names that begin alike', () {
    final seconds = List.filled(12, 3.0);
    final sut = newSut(seconds.sublist(0, 2))
      ..read(newList(seconds.sublist(0, 11)))
      ..read(newList(seconds));

    expect(sut.count, 12);
  });

  test('has nothing before the first piece is made', () {
    final sut = newSut(const []);

    expect((sut.count, sut.length), (0, Duration.zero));
    expect(sut.startOf(0), Duration.zero);
  });

  for (final (seconds, expected) in [(0, 0), (1, 0), (2, 1), (5, 2), (100, 2)]) {
    test('finds the piece closest to $seconds seconds', () {
      expect(newSut([3, 3, 3]).nearest(Duration(seconds: seconds)), expected);
    });
  }

  test('knows its newest pieces, and how long one can be', () {
    final sut = newSut([3, 3, 4, 3.2]);

    List<String> newest(int seconds) => [
      for (final piece in sut.newest(Duration(seconds: seconds))) piece.uri.pathSegments.last,
    ];
    expect(newest(8), ['x3.ts', 'x2.ts']);
    expect(newest(60), ['x3.ts', 'x2.ts', 'x1.ts', 'x0.ts']);
    expect(newSut(const []).newest(const Duration(seconds: 8)), isEmpty);
    expect(sut.longest, const Duration(seconds: 4));
  });

  test('counts on pieces of a second at least, whatever the server rounds to', () {
    final sut = newSut([0.3])..read(newList([0.3]).replaceFirst('TARGETDURATION:1', 'TARGETDURATION:0'));

    expect(sut.longest, const Duration(seconds: 1));
  });

  test('writes a list that starts later, with whole addresses', () {
    final text = newSut([3, 3.2, 4]).write(first: 1);

    expect(text.split('\n'), [
      '#EXTM3U',
      '#EXT-X-VERSION:3',
      '#EXT-X-TARGETDURATION:4',
      '#EXT-X-MEDIA-SEQUENCE:1',
      '#EXT-X-PLAYLIST-TYPE:EVENT',
      '#EXT-X-START:TIME-OFFSET=0,PRECISE=YES',
      '#EXTINF:3.200000,',
      'http://server/videos/c1/hls/x/x1.ts',
      '#EXTINF:4.000000,',
      'http://server/videos/c1/hls/x/x2.ts',
      '',
    ]);
  });

  test('says that the video is over only when all of it is listed', () {
    final sut = newSut([3, 3, 3], isComplete: true);

    expect(sut.write(first: 0, limit: 2), isNot(contains('#EXT-X-ENDLIST')));
    expect(sut.write(first: 0, limit: 2), isNot(contains('x2.ts')));
    expect(sut.write(first: 1), contains('#EXT-X-ENDLIST'));
  });
}
