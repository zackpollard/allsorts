import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_line.dart';
import 'fakes.dart';

class _Context {
  _Context({required bool isAdministrator}) {
    server = FakeServer({
      'GET /Users/Me': {
        'Id': 'u1',
        'Policy': {'IsAdministrator': isAdministrator},
      },
      'GET /DisplayPreferences/usersettings': <String, Object?>{},
    });
    final client = server.client();
    events = line.events(client);
    profile = Profile(client: client, logger: MemoryLogger());
    sut = ServerNotices(events: events, profile: profile, onDeleted: () => deletions++)
      ..all.listen((notice) => notices.add((notice.kind, notice.name)))
      ..start();
    addTearDown(sut.stop);
  }

  late final FakeServer server;
  final line = FakeLine();
  late final ServerEvents events;
  late final Profile profile;
  late final ServerNotices sut;
  final notices = <(ServerNoticeKind, String)>[];
  int deletions = 0;

  Future<void> start() async {
    await profile.load();
    line.open();
    await pumpEventQueue();
  }

  Future<void> emit(SessionMessageType type, [Object? data]) async {
    line.emit(type, data);
    await pumpEventQueue();
  }

  Future<void> reconnect() async {
    line
      ..drop()
      ..open();
    await pumpEventQueue();
  }
}

void main() {
  test('says once that the server restarts, and once that it is back', () async {
    final ctx = _Context(isAdministrator: false);
    await ctx.start();

    await ctx.emit(SessionMessageType.serverRestarting);
    await ctx.emit(SessionMessageType.serverShuttingDown);
    await ctx.reconnect();
    await ctx.reconnect();

    expect(ctx.notices, [(ServerNoticeKind.restarting, ''), (ServerNoticeKind.back, '')]);
  });

  for (final isAdministrator in [true, false]) {
    test('${isAdministrator ? 'tells' : 'spares'} ${isAdministrator ? 'administrators' : 'others'} '
        'about plugins and restarts to do', () async {
      final ctx = _Context(isAdministrator: isAdministrator);
      await ctx.start();

      await ctx.emit(SessionMessageType.packageInstallationCompleted, {'Name': 'Trailers'});
      await ctx.emit(SessionMessageType.restartRequired);

      expect(
        ctx.notices,
        isAdministrator
            ? [(ServerNoticeKind.pluginInstalled, 'Trailers'), (ServerNoticeKind.restartNeeded, '')]
            : isEmpty,
      );
    });
  }

  test('asks for the profile again when it changed, and when a change may have been missed', () async {
    final ctx = _Context(isAdministrator: false);
    await ctx.start();
    final before = ctx.server.to('/DisplayPreferences/usersettings').length;

    await ctx.emit(SessionMessageType.userUpdated, {'Id': 'u1'});
    await ctx.reconnect();

    expect(ctx.server.to('/DisplayPreferences/usersettings').length - before, 2);
  });

  test('tells when the person was removed', () async {
    final ctx = _Context(isAdministrator: false);
    await ctx.start();

    await ctx.emit(SessionMessageType.userDeleted, 'u1');

    expect(ctx.deletions, 1);
  });
}
