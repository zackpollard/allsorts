import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

BaseItemDto _new(String id, {String type = 'Episode', String? series, int? daysAgo}) => BaseItemDto({
  'Id': id,
  'Type': type,
  'SeriesId': ?series,
  if (daysAgo != null)
    'UserData': {'LastPlayedDate': DateTime.utc(2026, 12, 22).subtract(Duration(days: daysAgo)).toIso8601String()},
});

void main() {
  List<String?> merge({
    List<BaseItemDto> started = const [],
    List<BaseItemDto> nextUp = const [],
    List<BaseItemDto> watched = const [],
  }) => [for (final item in keepWatching(started: started, nextUp: nextUp, watched: watched)) item.id];

  group('keepWatching', () {
    test('mixes both lists by when something was watched, instead of putting one after the other', () {
      final ids = merge(
        started: [
          _new('film', type: 'Movie', daysAgo: 2),
          _new('b1', series: 'b', daysAgo: 9),
        ],
        nextUp: [
          _new('a2', series: 'a'),
          _new('c5', series: 'c'),
        ],
        watched: [
          _new('a1', series: 'a', daysAgo: 1),
          _new('c4', series: 'c', daysAgo: 5),
        ],
      );

      expect(ids, ['a2', 'film', 'c5', 'b1']);
    });

    test('has a series once, with the episode that was started', () {
      final ids = merge(
        started: [
          _new('a3', series: 'a', daysAgo: 1),
          _new('a1', series: 'a', daysAgo: 3),
        ],
        nextUp: [_new('a7', series: 'a')],
        watched: [_new('a6', series: 'a', daysAgo: 2)],
      );

      expect(ids, ['a3']);
    });

    test('goes by when the series was last watched, not only the episode that was started', () {
      final ids = merge(
        started: [
          _new('film', type: 'Movie', daysAgo: 3),
          _new('a3', series: 'a', daysAgo: 20),
        ],
        watched: [_new('a6', series: 'a', daysAgo: 1)],
      );

      expect(ids, ['a3', 'film']);
    });

    test('has no whole seasons or series', () {
      final ids = merge(
        started: [
          _new('season', type: 'Season', daysAgo: 1),
          _new('series', type: 'Series', daysAgo: 1),
        ],
        nextUp: [_new('a2', series: 'a')],
      );

      expect(ids, ['a2']);
    });

    test('leaves those without a date after the one before them', () {
      final ids = merge(
        started: [_new('film', type: 'Movie', daysAgo: 4)],
        nextUp: [
          _new('a2', series: 'a'),
          _new('b2', series: 'b'),
          _new('c2', series: 'c'),
        ],
        watched: [
          _new('a1', series: 'a', daysAgo: 1),
          _new('c1', series: 'c', daysAgo: 6),
        ],
      );

      expect(ids, ['a2', 'b2', 'film', 'c2']);
    });
  });
}
