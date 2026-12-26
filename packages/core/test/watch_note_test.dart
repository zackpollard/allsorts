import 'package:core/core.dart';
import 'package:core/src/downloads/note_teller.dart';
import 'package:core/src/downloads/watch_note.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_home.dart';
import 'fakes.dart';

final _now = DateTime.utc(2026, 5, 1, 12);

BaseItemDto _title(String type, {Duration? length = const Duration(minutes: 100)}) =>
    BaseItemDto({'Id': 'i', 'Type': type, 'RunTimeTicks': length?.inTicks});

void main() {
  group('a place', () {
    const minute = Duration(minutes: 1);
    for (final (name, item, at, place, isPlayed) in [
      ('at the start of a film is none', _title('Movie'), minute * 4, Duration.zero, null),
      ('in a film is kept', _title('Movie'), minute * 5, minute * 5, null),
      ('late in a film is kept', _title('Movie'), minute * 90, minute * 90, null),
      ('at the end of a film makes it watched', _title('Movie'), minute * 91, Duration.zero, true),
      ('in something short makes it watched', _title('Episode', length: minute * 4), minute, Duration.zero, true),
      (
        'at the start of something short is none',
        _title('Episode', length: minute * 4),
        minute ~/ 12,
        Duration.zero,
        null,
      ),
      ('in a song is never kept', _title('Audio', length: minute * 10), minute * 5, Duration.zero, null),
      ('at the start of an audiobook is none', _title('AudioBook'), minute * 4, Duration.zero, null),
      ('in an audiobook is kept from the fifth minute', _title('AudioBook'), minute * 5, minute * 5, null),
      ('late in an audiobook is kept', _title('AudioBook'), minute * 95, minute * 95, null),
      (
        'in the last five minutes of an audiobook makes it heard',
        _title('AudioBook'),
        minute * 96,
        Duration.zero,
        true,
      ),
      ('in a book is always kept', _title('Book'), minute * 99, minute * 99, null),
      ('on the cover of a book is one as well', _title('Book'), Duration.zero, Duration.zero, null),
      ('in something without a length makes it watched', _title('Movie', length: null), minute, Duration.zero, true),
    ]) {
      test(name, () {
        final note = const WatchNote().moveTo(at.inTicks, item: item, now: _now);
        expect((note.position, note.isPlayed), (place.inTicks, isPlayed));
        final counts = place > Duration.zero || isPlayed != null || item.type == BaseItemKind.book;
        expect(note.at, counts ? _now : null);
      });
    }

    group('of a film that was seen before', () {
      final seen = BaseItemDto({
        ..._title('Movie').json,
        'UserData': {'Played': true, 'LastPlayedDate': '2025-01-01T00:00:00.000Z'},
      });
      WatchNote watch(Duration until) =>
          const WatchNote().begin(item: seen, now: _now, isTold: false).moveTo(until.inTicks, item: seen, now: _now);

      test('leaves it seen, and only counts once it is one', () {
        final note = watch(minute * 4);
        expect((note.at, note.isPlayed, note.plays), (null, null, 1));
        final data = note.applyTo(seen.userData, runtime: seen.runTimeTicks);
        expect((data.played, data.lastPlayedDate), (true, DateTime.utc(2025)));
      });

      test('says when that was', () {
        for (final until in [minute * 50, minute * 95]) {
          expect(watch(until).at, _now);
          expect(watch(until).applyTo(seen.userData, runtime: seen.runTimeTicks).played, isTrue);
        }
      });
    });

    test('back at the start of a film is none, and it was still watched', () {
      final item = _title('Movie');
      final note = const WatchNote()
          .begin(item: item, now: _now, isTold: false)
          .moveTo((minute * 50).inTicks, item: item, now: _now.add(minute * 50))
          .moveTo(0, item: item, now: _now.add(minute * 51));
      expect((note.at, note.position), (_now.add(minute * 50), 0));
    });

    test('is not needed for a song to count as heard', () {
      final note = const WatchNote().begin(item: _title('Audio'), now: _now, isTold: false);
      expect((note.isPlayed, note.plays), (true, 1));
    });
  });

  group('what is known of a title', () {
    final known = UserItemDataDto.of(
      playbackPositionTicks: 5,
      playCount: 2,
      played: false,
      isFavorite: false,
      lastPlayedDate: DateTime.utc(2025),
      key: 'k',
    );

    test('has what happened here on top', () {
      final data = WatchNote(
        at: _now,
        position: 50,
        isPlayed: true,
        plays: 1,
        isFavorite: true,
      ).applyTo(known, runtime: 200);
      expect(data.json, {
        'PlaybackPositionTicks': 50,
        'PlayedPercentage': 25,
        'PlayCount': 3,
        'IsFavorite': true,
        'LastPlayedDate': '2026-05-01T12:00:00.000Z',
        'Played': true,
        'Key': 'k',
      });
    });

    test('stays where nothing happened', () {
      expect(const WatchNote().applyTo(known, runtime: 200).json, known.json);
      expect(const WatchNote(isFavorite: true).applyTo(known, runtime: 200).json, {...known.json, 'IsFavorite': true});
    });

    test('is forgotten when someone says they have not watched it', () {
      final note = const WatchNote(plays: 3).mark(isPlayed: false, now: _now);
      final data = note.applyTo(known, runtime: 200);
      expect((data.played, data.playCount, data.playbackPositionTicks, data.lastPlayedDate), (false, 0, 0, null));
      expect(note.begin(item: _title('Movie'), now: _now, isTold: false).isForgotten, isFalse);
      expect(note.like(isFavorite: true).isForgotten, isTrue);
    });
  });

  test('a note comes back as it was', () {
    final note = WatchNote(
      at: _now,
      position: 5,
      isPlayed: false,
      plays: 2,
      isForgotten: true,
      isFavorite: true,
      isTold: true,
    );
    final again = WatchNote.fromJson(note.toJson());
    expect(again.toJson(), note.toJson());
    expect(again.at, _now);
    expect(const WatchNote().toJson(), isEmpty);
  });

  group('all notes', () {
    late MemoryStore store;
    late DateTime now;
    var isKnown = true;
    setUp(() {
      store = MemoryStore();
      now = _now;
      isKnown = true;
    });
    WatchNotes open() => WatchNotes(store: store, accountId: 'srv/ann', isKnown: () => isKnown, now: () => now);
    WatchNote move(WatchNote note, int minutes) => note.moveTo(
      Duration(minutes: minutes).inTicks,
      item: _title('Movie'),
      now: now,
    );

    test('survive a restart, and go with the person', () async {
      await open().change('i', (note) => note.like(isFavorite: true), isTold: false);
      expect(open()['i']?.isFavorite, isTrue);
      await store.removeAll('srv/ann/');
      expect(open()['i'], isNull);
    });

    test('are not written for someone who has left', () async {
      isKnown = false;
      await open().change('i', (note) => note.like(isFavorite: true), isTold: false);
      expect(store.values, isEmpty);
    });

    test('write a place that moves on only now and then', () async {
      final sut = open();
      await sut.change('i', (note) => move(note, 10), isTold: false, isMoving: true);
      now = now.add(const Duration(seconds: 10));
      await sut.change('i', (note) => move(note, 11), isTold: false, isMoving: true);
      expect(open()['i']?.position, const Duration(minutes: 10).inTicks);
      expect(sut['i']?.position, const Duration(minutes: 11).inTicks);

      now = now.add(mediaPlaceInterval);
      await sut.change('i', (note) => move(note, 12), isTold: false, isMoving: true);
      expect(open()['i']?.position, const Duration(minutes: 12).inTicks);
      await sut.change('i', (note) => move(note, 13), isTold: false);
      expect(open()['i']?.position, const Duration(minutes: 13).inTicks);
    });

    test('are told in the order in which things happened, and only what the server has not heard', () async {
      final sut = open();
      await sut.change('b', (note) => move(note, 10), isTold: false);
      now = now.subtract(const Duration(hours: 1));
      await sut.change('a', (note) => move(note, 10), isTold: false);
      await sut.change('c', (note) => move(note, 10), isTold: true);
      expect(sut.untold.keys, ['a', 'b']);
    });

    test('stay to be told when only what came after them was heard', () async {
      final sut = open();
      await sut.change('i', (note) => note.like(isFavorite: true), isTold: false);
      await sut.change('i', (note) => move(note, 10), isTold: true);
      expect(sut.untold.keys, ['i']);
    });

    test('are forgotten once they are known, unless something has happened since', () async {
      final sut = open();
      await sut.change('a', (note) => move(note, 10), isTold: false);
      await sut.change('b', (note) => move(note, 10), isTold: false);
      final told = sut.untold;
      await sut.change('b', (note) => move(note, 20), isTold: false);
      await sut.forget(told);
      expect(sut['a'], isNull);
      expect(sut['b']?.position, const Duration(minutes: 20).inTicks);
      await sut.forget(sut.untold);
      expect(store.values, isEmpty);
    });
  });

  group('telling the server', () {
    late FakeHome home;
    late MemoryLogger logger;
    var deviceNow = _now;

    setUp(() {
      home = FakeHome()
        ..add({'Id': 'i', 'Type': 'Movie'})
        ..clock = () => _now;
      logger = MemoryLogger();
      deviceNow = _now;
    });

    Future<Map<String, UserItemDataDto?>> tell(Map<String, WatchNote> notes) async => Map.fromEntries(
      await NoteTeller(
        client: JellyfinClient(
          route: OneAddress(homeAddress),
          identity: const ClientIdentity(client: 'test', version: '1', device: 'test', deviceId: 'test'),
          transport: home,
          token: 'ann',
        ),
        logger: logger,
        now: () => deviceNow,
      ).tell(notes).toList(),
    );

    WatchNote watched({Duration ago = const Duration(hours: 1)}) =>
        WatchNote(at: deviceNow.subtract(ago), position: 700, isPlayed: false, plays: 1);

    test('asks first, and says when it was', () async {
      final told = await tell({'i': watched()});
      expect(home.requests, ['GET /GetUtcTime', 'GET /UserItems/i/UserData', 'POST /UserItems/i/UserData']);
      final marks = home.marks['ann/i']!;
      expect(marks['PlaybackPositionTicks'], 700);
      expect(marks['PlayCount'], 1);
      expect(marks['LastPlayedDate'], '2026-05-01T11:00:00.000Z');
      expect(told['i']?.playbackPositionTicks, 700);
    });

    test('leaves alone what was watched later elsewhere, and learns that', () async {
      home.mark('i', {'LastPlayedDate': '2026-05-01T11:30:00.000Z', 'PlaybackPositionTicks': 900});
      final told = await tell({'i': watched()});
      expect(home.requests.where((request) => request.startsWith('POST')), isEmpty);
      expect(told['i']?.playbackPositionTicks, 900);
    });

    test('says what happened after something was watched elsewhere, counting both', () async {
      home.mark('i', {'LastPlayedDate': '2026-05-01T10:30:00.000Z', 'PlaybackPositionTicks': 900, 'PlayCount': 4});
      await tell({'i': watched()});
      expect(home.marks['ann/i'], containsPair('PlaybackPositionTicks', 700));
      expect(home.marks['ann/i'], containsPair('PlayCount', 5));
    });

    for (final (name, off) in [('behind', const Duration(hours: -3)), ('ahead', const Duration(hours: 3))]) {
      test('knows who was later although this clock is $name', () async {
        deviceNow = _now.add(off);
        home.mark('i', {'LastPlayedDate': '2026-05-01T10:30:00.000Z', 'PlaybackPositionTicks': 900});
        await tell({'i': watched()});
        expect(home.marks['ann/i'], containsPair('LastPlayedDate', '2026-05-01T11:00:00.000Z'));

        home.mark('i', {'LastPlayedDate': '2026-05-01T11:30:00.000Z', 'PlaybackPositionTicks': 900});
        await tell({'i': watched()});
        expect(home.marks['ann/i'], containsPair('PlaybackPositionTicks', 900));
      });
    }

    test('never speaks of the future', () async {
      await tell({'i': watched(ago: const Duration(hours: -5))});
      expect(home.marks['ann/i'], containsPair('LastPlayedDate', '2026-05-01T12:00:00.000Z'));
    });

    test('says that something is a favourite whoever watched it later', () async {
      home.mark('i', {'LastPlayedDate': '2026-05-01T11:30:00.000Z', 'PlaybackPositionTicks': 900});
      await tell({'i': watched().like(isFavorite: true)});
      expect(home.marks['ann/i'], containsPair('IsFavorite', true));
      expect(home.marks['ann/i'], containsPair('PlaybackPositionTicks', 900));
      expect(home.marks['ann/i'], containsPair('LastPlayedDate', '2026-05-01T11:30:00.000Z'));
    });

    test('says nothing about a favourite that it already is', () async {
      home.mark('i', {'IsFavorite': true});
      await tell({'i': const WatchNote(isFavorite: true)});
      expect(home.requests.where((request) => request.startsWith('POST')), isEmpty);
    });

    test('has it forgotten when it was marked as not watched', () async {
      home.mark('i', {'LastPlayedDate': '2026-05-01T10:30:00.000Z', 'Played': true, 'PlayCount': 4});
      await tell({'i': const WatchNote().mark(isPlayed: false, now: deviceNow)});
      expect(home.requests, contains('DELETE /UserPlayedItems/i'));
      expect(home.marks['ann/i'], containsPair('Played', false));
      expect(home.marks['ann/i'], containsPair('LastPlayedDate', null));
    });

    test('is done with a title that the server no longer has', () async {
      final told = await tell({'gone': watched(), 'i': watched()});
      expect(told.keys, ['gone', 'i']);
      expect(told['gone'], isNull);
    });

    test('keeps the rest for later when the server goes away', () async {
      home.add({'Id': 'j', 'Type': 'Movie'});
      home.hold = (request) {
        home.isAway = request.uri.path.contains('/j/');
        return null;
      };
      final told = await tell({'i': watched(), 'j': watched()});
      expect(told.keys, ['i']);
    });

    test('keeps everything when the server does not know this person any more', () async {
      home.statuses['/UserItems/i/UserData'] = 401;
      expect(await tell({'i': watched(), 'j': watched()}), isEmpty);
      expect(home.requests, hasLength(2));
    });

    test('goes on after one that the server does not take', () async {
      home
        ..add({'Id': 'j', 'Type': 'Movie'})
        ..statuses['/UserItems/i/UserData'] = 500;
      expect((await tell({'i': watched(), 'j': watched()})).keys, ['j']);
      expect(logger.errors, hasLength(1));
    });

    test('does not even ask for the time when there is nothing to tell', () async {
      expect(await tell({}), isEmpty);
      expect(home.requests, isEmpty);
    });
  });
}
