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
