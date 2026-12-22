import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'account.dart';
import 'server_connector.dart';

typedef Wait = Future<void> Function(Duration duration);

class SignIn {
  SignIn({required this.server, required JellyfinClient client, required AccountStore accounts, Wait? wait})
    : _client = client,
      _accounts = accounts,
      _wait = wait ?? Future<void>.delayed;

  final ServerInfo server;
  final JellyfinClient _client;
  final AccountStore _accounts;
  final Wait _wait;

  Future<List<UserDto>> getPublicUsers() => _client.user.getPublicUsers();

  Future<bool> isQuickConnectEnabled() => _client.authentication.getQuickConnectEnabled();

  Future<Account> withPassword({required String username, required String password}) async => _finish(
    await _client.authentication.authenticateUserByName(
      body: AuthenticateUserByName.of(username: username, pw: password),
    ),
  );

  QuickConnect quickConnect({required void Function(String code) onCode}) => QuickConnect._(this, onCode);

  Future<Account> _finish(AuthenticationResult result) async {
    final user = result.user;
    final token = result.accessToken;
    if (user?.id == null || token == null) {
      throw const FormatException('Sign-in answer is incomplete');
    }

    final account = Account(
      serverId: server.id,
      serverName: server.name,
      baseUrl: server.baseUrl,
      userId: user!.id!,
      userName: user.name ?? '',
      token: token,
      imageTag: user.primaryImageTag,
    );
    await _accounts.signIn(account);
    return account;
  }
}

/// Shows a code until someone approves it on another device.
class QuickConnect {
  QuickConnect._(this._signIn, this._onCode);

  final SignIn _signIn;
  final void Function(String code) _onCode;
  bool _isCancelled = false;

  void cancel() => _isCancelled = true;

  /// Returns null when cancelled. A code that expires is replaced by a new one.
  Future<Account?> run() async {
    final api = _signIn._client.authentication;
    while (!_isCancelled) {
      final pending = await api.initiateQuickConnect();
      if (_isCancelled) {
        return null;
      }

      _onCode(pending.code ?? '');
      if (await _isApproved(pending.secret ?? '')) {
        final result = await api.authenticateWithQuickConnect(body: QuickConnectDto.of(secret: pending.secret));
        return _isCancelled ? null : _signIn._finish(result);
      }
    }
    return null;
  }

  Future<bool> _isApproved(String secret) async {
    while (true) {
      await _signIn._wait(quickConnectPollInterval);
      if (_isCancelled) {
        return false;
      }

      try {
        final state = await _signIn._client.authentication.getQuickConnectState(secret: secret);
        if (state.authenticated ?? false) {
          return !_isCancelled;
        }
      } on ServerUnreachable {
        continue;
      } on RequestRejected catch (error) {
        if (error.statusCode == 404) {
          return false;
        }

        rethrow;
      }
    }
  }
}
