import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../plain_text.dart';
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
  bool _isCancelled = false;
  bool _isIn = false;

  /// Whether the server has let someone in who still wanted that. It is so before the app hears of them.
  bool get isIn => _isIn;

  /// Leaves whoever is watching alone, even when an answer still comes in.
  void cancel() => _isCancelled = true;

  Future<List<UserDto>> getPublicUsers() => _client.user.getPublicUsers();

  /// [user] as someone on this server, who is signed in when there is a [token].
  Account accountOf(UserDto user, {String? token}) => Account(
    serverId: server.id,
    serverName: server.name,
    userId: user.id!,
    userName: user.name ?? '',
    token: token,
    imageTag: user.primaryImageTag,
  );

  Future<bool> isQuickConnectEnabled() => _client.authentication.getQuickConnectEnabled();

  /// What whoever runs the server has to say before someone signs in. Empty when that is nothing.
  Future<String> getMessage() async => plainText((await _client.branding.getBrandingOptions()).loginDisclaimer ?? '');

  /// Starts over for someone without their password. By default the server writes a PIN to a file on its own disk.
  Future<ForgotPasswordResult> forgotPassword(String username) =>
      _client.authentication.forgotPassword(body: ForgotPasswordDto.of(enteredUsername: username.trim()));

  /// Makes the PIN from that file the new password. Returns null when it is not the right one.
  Future<String?> redeemPin(String typed) async {
    // The server compares capitals, and keeps the password the way it was sent.
    final pin = typed.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    try {
      await _client.authentication.forgotPasswordPin(body: ForgotPasswordPinDto.of(pin: pin));
      return pin;
    } on RequestRejected catch (error) {
      if (error.statusCode == 404) {
        return null;
      }

      rethrow;
    }
  }

  /// Returns null when cancelled. The keyboard of a phone puts a space after every word that it suggests. No name on a
  /// server begins or ends with one, but a password may.
  Future<Account?> withPassword({required String username, required String password}) async => _finish(
    await _client.authentication.authenticateUserByName(
      body: AuthenticateUserByName.of(username: username.trim(), pw: password),
    ),
    isProven: password.isNotEmpty,
  );

  QuickConnect quickConnect({required void Function(String code) onCode}) => QuickConnect._(this, onCode);

  Future<Account?> _finish(AuthenticationResult result, {required bool isProven}) async {
    final user = result.user;
    final token = result.accessToken;
    if (user?.id == null || token == null) {
      throw const FormatException('Sign-in answer is incomplete');
    }

    final account = accountOf(user!, token: token);
    if (_isCancelled) {
      if (_accounts.find(account.id) == null) {
        await _client.withToken(token).session.reportSessionEnded().onError<ApiException>((_, _) {});
      }
      // The server has already ended an earlier sign-in of the same person here.
      await _accounts.update(account, (known) => known.copyWith(token: () => token));
      return null;
    }

    _isIn = true;
    await _accounts.signIn(account, address: server.baseUrl, isProven: isProven);
    return account;
  }
}

/// Shows a code until someone approves it on another device.
class QuickConnect {
  QuickConnect._(this._signIn, this._onCode);

  final SignIn _signIn;
  final void Function(String code) _onCode;

  bool get _isCancelled => _signIn._isCancelled;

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
        return _signIn._finish(result, isProven: true);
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
