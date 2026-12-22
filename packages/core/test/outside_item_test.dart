import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

void main() {
  test('an id from outside says what it is of', () {
    for (final kind in OutsideKind.values) {
      expect(readOutsideId(outsideId(kind, 603)), (kind: kind, number: 603));
    }
  });

  for (final id in [
    null,
    '',
    'f27caa37e5142225cceded48f6553502',
    'f27caa37-e514-2225-cced-ed48f6553502',
    'tmdb-film',
    'tmdb-film-',
    'tmdb-song-603',
    'tvdb-film-603',
    'tmdb-film-603-1',
  ]) {
    test('$id is not from outside', () {
      expect(readOutsideId(id), isNull);
      expect(BaseItemDto({'Id': id}).isOutside, isFalse);
    });
  }

  test('a title of the library is known outside by its number', () {
    expect(
      const BaseItemDto({
        'ProviderIds': {'Imdb': 'tt0133093', 'Tmdb': '603'},
      }).tmdbNumber,
      603,
    );
    expect(
      const BaseItemDto({
        'ProviderIds': {'Tmdb': 'nonsense'},
      }).tmdbNumber,
      isNull,
    );
    expect(const BaseItemDto({}).tmdbNumber, isNull);
  });
}
