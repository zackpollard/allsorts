import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _preferences = '/DisplayPreferences/usersettings';

void main() {
  (Profile, FakeServer, MemoryLogger) newSut() {
    final server = FakeServer({
      'GET /Users/Me': {
        'Id': 'u1',
        'Name': 'Zed',
        'Policy': {'EnableLiveTvManagement': true},
        'Configuration': {'EnableNextEpisodeAutoPlay': false, 'SubtitleMode': 'Smart'},
      },
      'GET $_preferences': {
        'Id': 'usersettings',
        'SortBy': 'SortName',
        'CustomPrefs': {'homesection0': 'resume', 'skipBackLength': '5000'},
      },
      'POST /Users/Configuration': 204,
      'POST $_preferences': 204,
    });
    final logger = MemoryLogger();
    return (Profile(client: server.client(), logger: logger), server, logger);
  }

  test('settings hold what they start with until the server has answered', () async {
    final (sut, _, _) = newSut();
    final autoplay = sut.configured('EnableNextEpisodeAutoPlay', initial: true);
    final section = sut.custom('homesection0', initial: 'none');
    expect((autoplay.value, section.value), (true, 'none'));

    await sut.load();

    expect((autoplay.value, section.value), (false, 'resume'));
    expect(sut.policy?.enableLiveTvManagement, isTrue);
    expect(sut.configured('SubtitleMode', initial: 'Default').value, 'Smart');
  });

  group('smaller copies are made', () {
    for (final (policy, expected) in const [
      (<String, Object?>{}, [true, true, false]),
      ({'EnableVideoPlaybackTranscoding': false}, [false, true, false]),
      ({'EnableAudioPlaybackTranscoding': false}, [true, false, false]),
      ({'EnablePlaybackRemuxing': false}, [false, false, false]),
    ]) {
      test('of films, albums and books for someone with $policy: $expected', () async {
        final server = FakeServer({
          'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed', 'Policy': policy},
          'GET $_preferences': {'Id': 'usersettings'},
        });
        final sut = Profile(client: server.client(), logger: MemoryLogger());
        const items = [BaseItemKind.movie, BaseItemKind.musicAlbum, BaseItemKind.audioBook];
        expect(items.map((type) => sut.canShrink(BaseItemDto.of(type: type))).last, isFalse);
        await sut.load();
        expect(items.map((type) => sut.canShrink(BaseItemDto.of(type: type))), expected);
      });
    }
  });

  test('a change made while loading survives the older answer', () async {
    final (sut, server, _) = newSut();
    final held = Completer<Object?>();
    final loaded = server.answers['GET $_preferences'];
    server.answers['GET $_preferences'] = Sequence([held, loaded]);
    final section = sut.custom('homesection0', initial: 'none');
    final loading = sut.load();
    await pumpEventQueue();

    section.value = 'nextup';
    await pumpEventQueue();
    held.complete(loaded);
    await loading;
    expect(section.value, 'nextup');
    await pumpEventQueue();

    expect(section.value, 'nextup');
    expect(server.requests.last.body, containsPair('CustomPrefs', containsPair('homesection0', 'nextup')));
  });

  test('loading does not write anything back', () async {
    final (sut, server, _) = newSut();
    sut.configured('EnableNextEpisodeAutoPlay', initial: true);

    await sut.load();
    await pumpEventQueue();

    expect(server.requests.where((request) => request.method == 'POST'), isEmpty);
  });

  test('a change sends everything else along unchanged, because the server replaces it all', () async {
    final (sut, server, _) = newSut();
    await sut.load();

    sut.configured('EnableNextEpisodeAutoPlay', initial: true).value = true;
    sut.custom('skipBackLength').value = '10000';
    await pumpEventQueue();

    expect(server.to('/Users/Configuration').single.body, {'EnableNextEpisodeAutoPlay': true, 'SubtitleMode': 'Smart'});
    final sent = server.to(_preferences).last;
    expect(sent.uri.queryParameters['client'], 'emby');
    expect(sent.body, {
      'Id': 'usersettings',
      'SortBy': 'SortName',
      'CustomPrefs': {'homesection0': 'resume', 'skipBackLength': '10000'},
    });
  });

  test('a change the server refuses is undone', () async {
    final (sut, server, logger) = newSut();
    await sut.load();
    server.answers['POST /Users/Configuration'] = 500;
    final autoplay = sut.configured('EnableNextEpisodeAutoPlay', initial: true);

    autoplay.value = true;
    await pumpEventQueue();

    expect(autoplay.value, isFalse);
    expect(logger.errors, hasLength(1));
  });

  test('the same setting is one object, so every screen follows it', () {
    final (sut, _, _) = newSut();

    expect(sut.custom('a'), same(sut.custom('a')));
  });

  test('a flag among the shared settings is written as text', () async {
    final (sut, server, _) = newSut();
    final flag = sut.customFlag('useEpisodeImages', initial: false);
    await sut.load();
    expect(flag.value, isFalse);
    expect(sut.customFlag('useEpisodeImages', initial: false), same(flag));

    flag.value = true;
    await pumpEventQueue();

    expect(server.requests.last.body, containsPair('CustomPrefs', containsPair('useEpisodeImages', 'true')));
  });

  test('a flag follows what the server has', () async {
    final (sut, server, _) = newSut();
    final flag = sut.customFlag('useEpisodeImages', initial: false);
    server.answers['GET $_preferences'] = {
      'CustomPrefs': {'useEpisodeImages': 'true'},
    };

    await sut.load();
    await pumpEventQueue();

    expect(flag.value, isTrue);
    expect(server.requests.where((request) => request.method == 'POST'), isEmpty);
  });

  for (final (policy, canChange) in [
    ({'EnableUserPreferenceAccess': true}, true),
    ({'EnableUserPreferenceAccess': false}, false),
    ({'EnableUserPreferenceAccess': false, 'IsAdministrator': true}, true),
  ]) {
    test('$policy ${canChange ? 'lets' : 'keeps'} someone change what the server keeps', () async {
      final (sut, server, _) = newSut();
      server.answers['GET /Users/Me'] = {'Id': 'u1', 'Policy': policy};
      expect(sut.canChange, isFalse);

      await sut.load();

      expect(sut.canChange, canChange);
    });
  }

  for (final (policy, canPlay, canManageCollections, canManageSubtitles) in [
    ({'EnableMediaPlayback': true, 'EnableCollectionManagement': true}, true, true, false),
    ({'EnableMediaPlayback': false, 'EnableSubtitleManagement': true}, false, false, true),
    ({'EnableCollectionManagement': false, 'IsAdministrator': true}, true, true, true),
  ]) {
    test('$policy says who may play, and who may change collections and subtitles', () async {
      final (sut, server, _) = newSut();
      server.answers['GET /Users/Me'] = {'Id': 'u1', 'Policy': policy};
      expect((sut.canPlayMedia, sut.canManageCollections, sut.canManageSubtitles), (true, false, false));

      await sut.load();

      expect(sut.canPlayMedia, canPlay);
      expect((sut.canManageCollections, sut.canManageSubtitles), (canManageCollections, canManageSubtitles));
    });
  }

  test('loading completes when the server cannot be reached', () async {
    final (sut, server, logger) = newSut();
    server.answers['GET /Users/Me'] = const ServerUnreachable('');

    await sut.load();

    expect(sut.user.value, isNull);
    expect(logger.errors, isNotEmpty);
  });
}
