import 'dart:convert';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _path = '/DisplayPreferences/settings';
const _account = 's1/u1';

/// Keeps what is sent, as Jellyfin does.
class _Server extends FakeServer {
  _Server() {
    answers['GET $_path'] = () => {'Id': 'x', 'Client': 'everyfin', 'CustomPrefs': kept};
    answers['POST $_path'] = (ApiRequest request) {
      kept = ((request.body! as Map<String, Object?>)['CustomPrefs']! as Map).cast();
      return null;
    };
  }

  Map<String, Object?> kept = {'chromecastVersion': 'stable'};

  Map<String, Object?> get settings => jsonDecode(kept['settings']! as String) as Map<String, Object?>;

  set settings(Map<String, Object?> settings) => kept = {'settings': jsonEncode(settings)};

  int get writes => to(_path).where((request) => request.method == 'POST').length;
}

/// One TV of the person.
class _Tv {
  _Tv(this.server, {Map<String, String> values = const {}}) : store = MemoryStore(values);

  final _Server server;
  final MemoryStore store;
  final logger = MemoryLogger();
  DateTime now = DateTime.utc(2026, 12, 1);
  bool isKnown = true;

  late final sut = FollowingSettings(
    store: store,
    client: server.client(),
    accountId: _account,
    now: () => now,
    isKnown: () => isKnown,
    logger: logger,
  );
  late final person = PersonPreferences(sut, _account);
}

/// How large everything could be drawn before there were levels.
enum _OldSize { normal, larger, largest }

/// Notes which keys it is asked for.
class _AskedStore extends MemoryStore {
  final asked = <String>{};

  @override
  String? read(String key) {
    asked.add(key);
    return super.read(key);
  }
}

void main() {
  late _Server server;
  setUp(() => server = _Server());

  test('a choice made on one TV is there on the next', () async {
    final first = _Tv(server);
    first.person.nextUpDays.value = 30;
    first.person.reading.clock.value = ClockFormat.hours12;
    await pumpEventQueue();
    final second = _Tv(server);
    final days = <int>[];
    second.person.nextUpDays.listen(days.add);

    await second.sut.sync();

    expect(days, [30]);
    expect(second.person.reading.clock.value, ClockFormat.hours12);
    expect(PersonPreferences(second.store, _account).nextUpDays.value, 30);
  });

  test('the newest change wins, whichever TV it was made on', () async {
    final first = _Tv(server)..person.nextUpDays.value = 30;
    await pumpEventQueue();
    final second = _Tv(server)..now = first.now.add(const Duration(minutes: 1));
    server.answers['GET $_path'] = const ServerUnreachable('off');
    second.person.nextUpDays.value = 90;
    first.now = first.now.add(const Duration(minutes: 2));
    first.person.hasClock.value = false;
    await pumpEventQueue();
    expect(second.logger.errors, isEmpty);
    server.answers['GET $_path'] = () => {'CustomPrefs': server.kept};

    await second.sut.sync();
    await first.sut.sync();
    await second.sut.sync();

    expect((first.person.nextUpDays.value, first.person.hasClock.value), (90, false));
    expect((second.person.nextUpDays.value, second.person.hasClock.value), (90, false));
  });

  test('going back to what the app starts with is a change too', () async {
    final first = _Tv(server)..person.hasClock.value = false;
    await pumpEventQueue();
    final second = _Tv(server);
    await second.sut.sync();
    expect(second.person.hasClock.value, isFalse);

    second.person.hasClock.value = true;
    await pumpEventQueue();
    await first.sut.sync();

    expect(first.person.hasClock.value, isTrue);
  });

  test('a change on a TV with a clock that is behind still counts as newer than what it knew', () async {
    _Tv(server).person.nextUpDays.value = 30;
    await pumpEventQueue();
    final lost = _Tv(server)..now = DateTime.utc(1970);
    await lost.sut.sync();

    lost.person.nextUpDays.value = 90;
    await pumpEventQueue();

    expect((server.settings['next_up_days']! as List).first, '90');
  });

  test('what a TV had before it knew of the server is kept, unless the server has something else', () async {
    server.settings = {
      'next_up_days': ['30', 5],
    };
    final sut = _Tv(server, values: {'$_account/next_up_days': '90', '$_account/language': 'de'});

    await sut.sut.sync();

    expect(sut.person.nextUpDays.value, 30);
    expect(server.settings['language'], ['de', 0]);
  });

  test('writes nothing when both sides have the same', () async {
    final sut = _Tv(server)..person.nextUpDays.value = 30;
    await pumpEventQueue();

    await sut.sut.sync();
    await _Tv(server).sut.sync();

    expect(server.writes, 1);
  });

  test('a row of changes at once is sent together', () async {
    final sut = _Tv(server);
    for (var size = 105; size <= 150; size += 5) {
      sut.person.subtitleSize.value = size;
    }
    await pumpEventQueue();

    expect(server.writes, 1);
    expect((server.settings['subtitle_size']! as List).first, '150');
  });

  test('leaves everything else in place, also settings of a newer app', () async {
    server.kept = {
      'chromecastVersion': 'stable',
      'settings': '{"from_the_future":["1",7],"subtitle_color":["purple",7],"theme_songs":["off",7]}',
    };
    final sut = _Tv(server);
    await sut.sut.sync();
    expect((sut.person.subtitleColor.value, sut.person.hasThemeSongs.value), (sut.person.subtitleColor.initial, false));

    sut.person.nextUpDays.value = 30;
    await pumpEventQueue();

    expect(server.kept['chromecastVersion'], 'stable');
    expect(server.settings, containsPair('from_the_future', ['1', 7]));
    expect(server.settings, containsPair('subtitle_color', ['purple', 7]));
    expect(server.settings, containsPair('theme_songs', ['off', 7]));
  });

  for (final (level, size, stored) in [(125, _OldSize.largest, 'largest'), (80, _OldSize.normal, '80')]) {
    test('an app from before the zoom levels takes $level % for ${size.name}, and leaves it as it is', () async {
      _Tv(server).person.zoom.value = level;
      await pumpEventQueue();
      final before = _Tv(server);
      final old = Setting.choice(before.sut, '$_account/display_size', _OldSize.values, initial: _OldSize.normal);

      await before.sut.sync();

      expect(old.value, size);
      expect((server.settings['display_size']! as List).first, stored);
    });
  }

  test('nonsense on the server is no obstacle', () async {
    for (final nonsense in ['{', '[1]', '{"next_up_days":"soon"}']) {
      server.kept = {'settings': nonsense};
      final sut = _Tv(server)..person.nextUpDays.value = 30;
      await pumpEventQueue();

      expect(sut.person.nextUpDays.value, 30);
      expect((server.settings['next_up_days']! as List).first, '30');
    }
  });

  test('a server that refuses is no error', () async {
    server.answers['GET $_path'] = 403;
    final sut = _Tv(server)..person.nextUpDays.value = 30;

    await sut.sut.sync();

    expect(sut.person.nextUpDays.value, 30);
    expect(sut.logger.errors, isEmpty);
    expect(server.writes, 0);
  });

  test('nothing comes back to a TV that the person was removed from meanwhile', () async {
    server.settings = {
      'next_up_days': ['30', 5],
    };
    final sut = _Tv(server);
    final syncing = sut.sut.sync();
    sut.isKnown = false;

    await syncing;

    expect(sut.store.values, isEmpty);
  });

  test('what depends on the TV or was only left that way stays here', () async {
    final sut = _Tv(server);
    sut.person
      ..hdrBrightness.value = 80
      ..rememberSearch('film')
      ..rememberTracks('a', const SeriesTracks(areSubtitlesOff: true));
    await pumpEventQueue();

    expect(server.requests, isEmpty);
  });

  // A new setting has to be put on one side or the other: here, or among those followed.
  test('every setting of a person either follows them or is known to stay', () {
    const staying = {
      'channel_filter',
      'custom_quality',
      'download_quality',
      'music_download_quality',
      'custom_download_quality',
      'hdr_brightness',
      'playback_info',
      'searches',
      'series_tracks',
      'suggestions', //
    };
    final store = _AskedStore();

    PersonPreferences(store, _account);
    PhotoPreferences(store, _account);
    BookPreferences(store, _account);

    expect(store.asked, {
      for (final name in {...FollowingSettings.followed, ...staying}) '$_account/$name',
    });
  });
}
