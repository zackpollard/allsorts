@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

/// Runs against the server started by `tool/test_server/start.py`.
void main() {
  final state = File('${Platform.environment['TEST_SERVER'] ?? '../../.test-server'}/server.json');
  if (!state.existsSync()) {
    test('test server', () {}, skip: 'Start it with tool/test_server/start.py');
    return;
  }

  final server = jsonDecode(state.readAsStringSync()) as Map<String, dynamic>;
  final transport = IoTransport();
  final anonymous = JellyfinClient(
    route: OneAddress(Uri.parse(server['url'] as String)),
    identity: const ClientIdentity(client: 'api-test', version: '1', device: 'test', deviceId: 'api-test'),
    transport: transport,
  );
  late JellyfinClient client;

  setUpAll(() async {
    final result = await anonymous.authentication.authenticateUserByName(
      body: AuthenticateUserByName.of(username: server['username'] as String, pw: server['password'] as String),
    );
    client = anonymous.withToken(result.accessToken);
  });
  tearDownAll(transport.close);

  test('rejects a wrong password as unauthorized', () {
    expect(
      anonymous.authentication.authenticateUserByName(
        body: AuthenticateUserByName.of(username: 'tester', pw: 'wrong'),
      ),
      throwsA(isA<RequestRejected>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
    );
  });

  test('approves a Quick Connect code from another session', () async {
    // Signing in again on the same device revokes that device's earlier token.
    final anonymous = JellyfinClient(
      route: client.route,
      identity: const ClientIdentity(client: 'api-test', version: '1', device: 'other', deviceId: 'api-test-2'),
      transport: transport,
    );
    final pending = await anonymous.authentication.initiateQuickConnect();
    await client.authentication.authorizeQuickConnect(code: pending.code!);
    final approved = await anonymous.authentication.getQuickConnectState(secret: pending.secret!);
    final result = await anonymous.authentication.authenticateWithQuickConnect(
      body: QuickConnectDto.of(secret: pending.secret),
    );

    expect(approved.authenticated, isTrue);
    expect(result.accessToken, isNotEmpty);
  });

  test('lists films with their images', () async {
    final films = await client.library.getItems(recursive: true, includeItemTypes: [BaseItemKind.movie]);

    expect(films.totalRecordCount, 8);
    expect(films.items.every((film) => film.imageTags?['Primary'] != null), isTrue);
  });

  test('reports an unreachable server', () {
    final offline = JellyfinClient(
      route: OneAddress(Uri.parse('http://127.0.0.1:9')),
      identity: anonymous.identity,
      transport: transport,
    );

    expect(offline.system.getPublicSystemInfo(), throwsA(isA<ServerUnreachable>()));
  });
}
