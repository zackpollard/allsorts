import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

void main() {
  test('a series says for how long it ran', () {
    for (final (facts, expected) in [
      ({'ProductionYear': 2010, 'Status': 'Continuing'}, '2010–'),
      ({'ProductionYear': 2010, 'Status': 'Ended', 'EndDate': '2014-05-01T00:00:00Z'}, '2010–2014'),
      ({'ProductionYear': 2010, 'Status': 'Ended', 'EndDate': '2010-05-01T00:00:00Z'}, '2010'),
      ({'ProductionYear': 2010, 'Status': 'Ended'}, '2010'),
      (<String, Object?>{'Status': 'Ended'}, null),
    ]) {
      expect(BaseItemDto({'Type': 'Series', ...facts}).years, expected);
    }
    expect(
      const BaseItemDto({'Type': 'Movie', 'ProductionYear': 1999, 'EndDate': '2014-05-01T00:00:00Z'}).years,
      '1999',
    );
  });

  test('nothing is left to watch in what is marked as watched', () {
    const left = {'UnplayedItemCount': 3};
    expect(const BaseItemDto({'UserData': left}).unplayedCount, 3);
    expect(
      const BaseItemDto({
        'UserData': {...left, 'Played': true},
      }).unplayedCount,
      0,
    );
    expect(const BaseItemDto({}).unplayedCount, 0);
  });

  for (final (text, rotation, shape) in [
    ('16:9', null, 16 / 9),
    ('2.40:1', 0, 2.4),
    ('1.85:1', 180, 1.85),
    ('16:9', 90, null),
    ('16:9', -90, null),
    ('0:1', null, null),
    ('4:0', null, null),
    ('wide', null, null),
    ('', null, null),
    (null, null, null),
  ]) {
    test('the picture has the shape $shape when the server says "$text", turned by $rotation', () {
      final source = MediaSourceInfo({
        'MediaStreams': [
          {'Type': 'Audio'},
          {'Type': 'Video', 'AspectRatio': text, 'Rotation': rotation},
        ],
      });

      expect(source.aspectRatio, shape);
    });
  }

  group('what is left', () {
    BaseItemDto film({int minutes = 90, int seen = 0}) => BaseItemDto({
      'RunTimeTicks': Duration(minutes: minutes).inTicks,
      'UserData': {'PlaybackPositionTicks': Duration(minutes: seen).inTicks},
    });

    test('is known of what is half watched', () => expect(film(seen: 66).remaining, const Duration(minutes: 24)));
    test('is not said of what has not begun', () => expect(film().remaining, isNull));
    test('is not said of what is as good as over', () => expect(film(seen: 90).remaining, isNull));
    test('is not known without a length', () {
      const item = BaseItemDto({
        'UserData': {'PlaybackPositionTicks': 5},
      });
      expect(item.remaining, isNull);
    });
    test('goes from another place as well', () {
      expect(film(seen: 66).leftFrom(const Duration(minutes: 30)), const Duration(minutes: 60));
    });
  });

  group('an episode knows of its series', () {
    const episode = {'Type': 'Episode', 'SeriesId': 's1', 'SeriesName': 'Harbour'};

    test('its name and its pictures', () {
      final card = const BaseItemDto({
        ...episode,
        'Taglines': <String>[],
        'ParentLogoItemId': 's1',
        'ParentLogoImageTag': 'l1',
        'ParentBackdropItemId': 's1',
        'ParentBackdropImageTags': ['b1'],
      }).seriesCard;

      expect((card.id, card.type, card.name), ('s1', BaseItemKind.series, 'Harbour'));
      expect(card.logo, const Artwork(itemId: 's1', type: ImageType.logo, tag: 'l1'));
      expect(card.backdrop, const Artwork(itemId: 's1', type: ImageType.backdrop, tag: 'b1'));
      expect(card.mayHaveTagline, isTrue);
    });

    test('but takes no picture of its season for one of the series', () {
      final card = const BaseItemDto({
        ...episode,
        'ParentLogoItemId': 'season1',
        'ParentLogoImageTag': 'l1',
        'ParentBackdropItemId': 'season1',
        'ParentBackdropImageTags': ['b1'],
      }).seriesCard;

      expect((card.logo, card.backdrop), (null, null));
    });
  });

  test('a series may have a tagline until the server says there is none', () {
    expect(const BaseItemDto({'Type': 'Series', 'Taglines': <String>[]}).mayHaveTagline, isFalse);
    expect(const BaseItemDto({'Type': 'Series'}).mayHaveTagline, isTrue);
    expect(const BaseItemDto({'Type': 'Episode'}).mayHaveTagline, isFalse);
  });

  test('only an episode without a file is missing', () {
    expect(const BaseItemDto({'Type': 'Episode', 'LocationType': 'Virtual'}).isMissing, isTrue);
    expect(const BaseItemDto({'Type': 'Episode', 'LocationType': 'FileSystem'}).isMissing, isFalse);
    expect(const BaseItemDto({'Type': 'Season', 'LocationType': 'Virtual'}).isMissing, isFalse);
  });

  test('a programme knows how far it is, but only while it is on', () {
    final start = DateTime.utc(2024, 5, 1, 20);
    final program = BaseItemDto({
      'Type': 'Program',
      'StartDate': start.toIso8601String(),
      'EndDate': start.add(const Duration(hours: 1)).toIso8601String(),
    });

    expect(program.airingProgress(start.add(const Duration(minutes: 15))), 0.25);
    expect(program.airingProgress(start.subtract(const Duration(minutes: 1))), isNull);
    expect(program.airingProgress(start.add(const Duration(minutes: 61))), isNull);
    expect(const BaseItemDto({'Type': 'Program'}).airingProgress(start), isNull);
  });
}
