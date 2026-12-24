import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

Map<String, Object?> _size(int width, {int count = 250}) => {
  'Width': width,
  'Height': width * 9 ~/ 16,
  'TileWidth': 10,
  'TileHeight': 10,
  'ThumbnailCount': count,
  'Interval': 10000,
};

void main() {
  final source = MediaSourceInfo.of(id: 'v1');
  BaseItemDto item(Map<String, Object?> sizes) => BaseItemDto({
    'Id': 'item1',
    'Trickplay': {
      'v1': sizes,
      'v2': {'9999': _size(9999)},
    },
  });

  test('takes the sharpest pictures that are not wider than needed', () {
    final sizes = item({'640': _size(640), '320': _size(320), '160': _size(160)});

    expect(SeekPreviews.of(sizes, source, maxWidth: 400)?.width, 320);
    expect(SeekPreviews.of(sizes, source, maxWidth: 100)?.width, 160);
  });

  test('does without when the server has made none, or left something out', () {
    expect(SeekPreviews.of(const BaseItemDto({'Id': 'item1'}), source, maxWidth: 400), isNull);
    expect(SeekPreviews.of(item({}), source, maxWidth: 400), isNull);
    expect(
      SeekPreviews.of(
        item({
          '320': {..._size(320), 'Interval': 0},
        }),
        source,
        maxWidth: 400,
      ),
      isNull,
    );
  });

  final sut = SeekPreviews.of(item({'320': _size(320)}), source, maxWidth: 400)!;

  for (final (seconds, preview) in [
    (0, (sheet: 0, column: 0, row: 0)),
    (19, (sheet: 0, column: 1, row: 0)),
    (120, (sheet: 0, column: 2, row: 1)),
    (1230, (sheet: 1, column: 3, row: 2)),
    (99999, (sheet: 2, column: 9, row: 4)),
  ]) {
    test('finds the picture for $seconds s', () => expect(sut.at(Duration(seconds: seconds)), preview));
  }

  test('knows how much of the video is on a sheet', () => expect(sut.sheetLength, const Duration(seconds: 1000)));

  for (final (pictures, sheets) in [(250, 3), (101, 2), (100, 1), (1, 1)]) {
    test('has $sheets sheets for $pictures pictures', () {
      final info = _size(320, count: pictures);
      expect(SeekPreviews.of(item({'320': info}), source, maxWidth: 400)!.sheetCount, sheets);
    });
  }

  test('asks for a sheet of the version that plays, with the sign-in that it needs', () {
    final uri = sut.sheetUri(FakeServer().client(), 2);

    expect(uri.path, '/Videos/v1/Trickplay/320/2.jpg');
    expect(uri.queryParameters, {'mediaSourceId': 'v1', 'ApiKey': 'token'});
  });
}
