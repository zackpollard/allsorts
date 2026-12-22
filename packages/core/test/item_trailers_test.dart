import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

void main() {
  group('youTubeTrailer', () {
    for (final (address, id) in [
      ('https://www.youtube.com/watch?v=a-B_1', 'a-B_1'),
      ('http://youtube.com/watch?feature=share&v=a1', 'a1'),
      ('https://m.youtube.com/watch?v=a1', 'a1'),
      ('https://youtu.be/a1?t=3', 'a1'),
      ('https://www.youtube.com/embed/a1', 'a1'),
      ('https://www.youtube-nocookie.com/embed/a1', 'a1'),
      ('https://www.youtube.com/@someone/videos', null),
      ('https://www.youtube.com/watch?v=a1/../b', null),
      ('https://example.com/watch?v=a1', null),
      ('youtube.com', null),
      ('', null),
      (null, null),
    ]) {
      test('of $address is $id', () {
        final item = BaseItemDto({
          'RemoteTrailers': [
            {'Url': address},
          ],
        });

        expect(item.youTubeTrailer?.id, id);
      });
    }

    test('passes over links that lead elsewhere', () {
      final trailer = BaseItemDto(const {
        'RemoteTrailers': [
          {'Url': 'https://example.com/trailer'},
          {'Url': 'https://youtu.be/a1'},
        ],
      }).youTubeTrailer!;

      expect('${trailer.page}', 'https://www.youtube.com/watch?v=a1');
      expect(trailer.shortAddress, 'youtu.be/a1');
    });
  });
}
