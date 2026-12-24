import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

/// Someone signed in at the server of `tool/test_server`, or at another one whose folder `TEST_SERVER` names.
class LiveContext {
  LiveContext._(this.client, this.user);

  final JellyfinClient client;
  final UserDto user;
  final logger = MemoryLogger();
  final store = MemoryStore();
  late final library = Library(client: client, logger: logger);
}

/// Calls [body] with a way to the server that is there once a test runs. Without a server there is one skipped test.
void withServer(String name, void Function(LiveContext Function() find) body) {
  final state = File('${Platform.environment['TEST_SERVER'] ?? '../../.test-server'}/server.json');
  if (!state.existsSync()) {
    test('test server', () {}, skip: 'Start it with tool/test_server/start.py');
    return;
  }

  final server = jsonDecode(state.readAsStringSync()) as Map<String, dynamic>;
  final transport = IoTransport();
  late LiveContext ctx;
  setUpAll(() async {
    final anonymous = JellyfinClient(
      route: OneAddress(Uri.parse(server['url'] as String)),
      identity: ClientIdentity(client: 'core-test', version: '1', device: 'test', deviceId: 'core-test-$name'),
      transport: transport,
    );
    final result = await anonymous.authentication.authenticateUserByName(
      body: AuthenticateUserByName.of(username: server['username'] as String, pw: server['password'] as String),
    );
    ctx = LiveContext._(anonymous.withToken(result.accessToken), result.user!);
  });
  tearDownAll(transport.close);
  body(() => ctx);
}
