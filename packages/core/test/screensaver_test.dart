import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

Map<String, Object?> _newTitle(String id, {String? rating, String type = 'Movie'}) => {
  'Id': id,
  'Type': type,
  'OfficialRating': ?rating,
};

void main() {
  group('PictureShow', () {
    (PictureShow, FakeServer) newSut(Object? answer, {bool isForAllAges = true}) {
      final server = FakeServer({'GET /Items': answer});
      return (PictureShow(client: server.client(), isForAllAges: isForAllAges), server);
    }

    Object newAnswer(List<Map<String, Object?>> titles) => {'Items': titles};

    test('leaves out what has no rating when children may see it', () async {
      final titles = [
        _newTitle('rated', rating: 'PG'),
        _newTitle('none'),
        _newTitle('nr', rating: 'NR'),
        _newTitle('artist', type: 'MusicArtist'),
      ];
      final (sut, server) = newSut(newAnswer(titles));

      final shown = {(await sut.next())?.id, (await sut.next())?.id};

      expect(shown, {'rated', 'artist'});
      expect(server.to('/Items').single.uri.queryParameters['maxOfficialRating'], 'PG-13');
    });

    test('shows everything otherwise', () async {
      final (sut, server) = newSut(newAnswer([_newTitle('none')]), isForAllAges: false);

      expect((await sut.next())?.id, 'none');
      expect(server.to('/Items').single.uri.queryParameters, isNot(contains('maxOfficialRating')));
    });

    test('asks for more once all have been shown', () async {
      final (sut, _) = newSut(
        Sequence([
          newAnswer([_newTitle('a', rating: 'G')]),
          newAnswer([_newTitle('b', rating: 'G')]),
        ]),
      );

      expect([(await sut.next())?.id, (await sut.next())?.id], ['a', 'b']);
    });

    test('has nothing in an empty library', () async {
      final (sut, _) = newSut(newAnswer(const []));

      expect(await sut.next(), isNull);
    });
  });

  test('the screensaver never starts by itself when it is off', () {
    final sut = DevicePreferences(MemoryStore());
    expect(sut.screensaverDelay, const Duration(minutes: 5));

    sut.screensaver.value = ScreensaverKind.off;

    expect(sut.screensaverDelay, isNull);
  });
}
