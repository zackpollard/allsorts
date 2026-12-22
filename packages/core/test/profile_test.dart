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

  test('loading completes when the server cannot be reached', () async {
    final (sut, server, logger) = newSut();
    server.answers['GET /Users/Me'] = const ServerUnreachable('');

    await sut.load();

    expect(sut.user.value, isNull);
    expect(logger.errors, isNotEmpty);
  });
}
