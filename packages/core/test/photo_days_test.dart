import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

BaseItemDto _photo(int number, {int? day, String type = 'Photo'}) => BaseItemDto({
  'Id': 'p$number',
  'Type': type,
  if (day != null) 'PremiereDate': DateTime.utc(2025, 7, day, 14).toIso8601String(),
});

PagedList<BaseItemDto> _list(List<BaseItemDto> items, {int pageSize = 4}) => PagedList(
  pageSize: pageSize,
  load: (start, limit) async => (items: [...items.skip(start).take(limit)], total: items.length),
);

/// `4 July` for a day, and the places of the pictures otherwise.
List<String> _describe(PhotoDays sut, {int columns = 3}) => [
  for (final line in sut.linesFor(columns))
    switch (line) {
      DayLine(:final day) => day == null ? 'no day' : '${day.day} July',
      PictureLine(:final start, :final count) => [for (var i = 0; i < count; i++) start + i].join(' '),
    },
];

void main() {
  test('begins a line with every day', () async {
    final items = _list([
      for (final day in [5, 5, 5, 5, 4, 2, 2]) _photo(day, day: day),
    ], pageSize: 10);
    await items.ensure(0);

    expect(_describe(PhotoDays(items, hasDays: true, ahead: 10)), [
      '5 July',
      '0 1 2',
      '3',
      '4 July',
      '4',
      '2 July',
      '5 6',
    ]);
  });

  test('has no days where the list goes by something else', () async {
    final items = _list([
      for (final day in [5, 4, 2, 2]) _photo(day, day: day),
    ], pageSize: 10);
    await items.ensure(0);

    expect(_describe(PhotoDays(items, hasDays: false, ahead: 10)), ['0 1 2', '3']);
  });

  test('says nothing about folders, and that a picture has no day', () async {
    final items = _list([
      _photo(1, type: 'PhotoAlbum'),
      _photo(2, type: 'Folder'),
      _photo(3, day: 5),
      _photo(4),
    ], pageSize: 10);
    await items.ensure(0);

    expect(_describe(PhotoDays(items, hasDays: true, ahead: 10)), ['0 1', '5 July', '2', 'no day', '3']);
  });

  test('goes on as the list arrives, with some empty places after what is known', () async {
    final items = _list([for (var i = 0; i < 40; i++) _photo(i, day: 30 - i ~/ 5)]);
    await items.ensure(0);
    final sut = PhotoDays(items, hasDays: true, ahead: 5);

    expect((sut.known, sut.count), (4, 9));
    expect(_describe(sut), ['30 July', '0 1 2', '3 4 5', '6 7 8']);
    expect(sut.read(), isFalse);

    // A page further on says nothing yet about where its first day begins.
    await items.ensure(8);
    expect(sut.read(), isFalse);
    await items.ensure(4);
    expect(sut.read(), isTrue);
    expect((sut.known, sut.count), (12, 17));
    expect(_describe(sut).take(5), ['30 July', '0 1 2', '3 4', '29 July', '5 6 7']);
  });

  test('has only empty places while nothing from the start on is there', () async {
    final items = _list([for (var i = 0; i < 40; i++) _photo(i, day: 30 - i ~/ 5)]);
    await items.ensure(20);

    expect(_describe(PhotoDays(items, hasDays: true, ahead: 5)), ['0 1 2', '3 4']);
  });

  group('of a list that was asked for anew', () {
    Future<PhotoDays> knowAll(List<BaseItemDto> photos) async {
      final items = _list(photos);
      final sut = PhotoDays(items, hasDays: true, ahead: 5);
      for (var i = 0; i < photos.length; i++) {
        await items.ensure(i);
        sut.read();
      }
      return sut;
    }

    final photos = [
      for (final (number, day) in [9, 9, 9, 8, 8, 7, 7, 7, 7, 6].indexed) _photo(number, day: day),
    ];

    test('stay as they were, although only some of it is there again', () async {
      final before = await knowAll(photos);
      final items = _list(photos);
      await items.ensure(8);

      final sut = PhotoDays(items, hasDays: true, ahead: 5, before: before);

      expect((sut.known, sut.count), (10, 10));
      expect(_describe(sut), _describe(before));
      await items.ensure(0);
      expect(sut.read(), isFalse);
    });

    test('change with each part that comes', () async {
      final before = await knowAll(photos);
      final items = _list([_photo(20, day: 10), ...photos]);
      await items.ensure(8);
      final sut = PhotoDays(items, hasDays: true, ahead: 5, before: before);
      expect((sut.known, sut.count), (11, 11));

      await items.ensure(0);
      expect(sut.read(), isTrue);
      await items.ensure(4);
      expect(sut.read(), isTrue);

      expect(_describe(sut), _describe(await knowAll([_photo(20, day: 10), ...photos])));
    });

    test('end where that does now', () async {
      final before = await knowAll(photos);
      final items = _list(photos.sublist(0, 4));
      await items.ensure(8);

      final sut = PhotoDays(items, hasDays: true, ahead: 5, before: before);

      expect((sut.known, sut.count), (4, 4));
      expect(_describe(sut), ['9 July', '0 1 2', '8 July', '3']);
    });
  });

  test('is empty with the list', () async {
    final items = _list(const []);
    await items.ensure(0);

    expect(_describe(PhotoDays(items, hasDays: true, ahead: 5)), isEmpty);
  });
}
