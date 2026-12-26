import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/account.dart';
import '../ports.dart';

/// What a Chromecast shows the server so that it may play for someone. It gets a sign-in of its own where it can, which
/// ends without theirs.
///
/// There is never more than one for a person on this device: the server ends the last one when it makes the next.
class CastSignIn {
  /// [client] is signed in as [account]. Whatever comes to [onToken] has no place in a log.
  CastSignIn({
    required JellyfinClient client,
    required Account account,
    required KeyValueStore store,
    required Logger logger,
    void Function(String token)? onToken,
  }) : _client = client,
       _deviceId = '${client.identity.deviceId}-cast-${account.userId}',
       _key = _keyOf(account),
       _own = store.read(_keyOf(account)),
       _store = store,
       _onToken = onToken,
       _logger = logger {
    if (_own case final token?) {
      _onToken?.call(token);
    }
  }

  final JellyfinClient _client;
  final String _deviceId;
  final String _key;
  final KeyValueStore _store;
  final void Function(String token)? _onToken;
  final Logger _logger;

  /// Known from the start, because the server still has to hear of it when the store has forgotten the person.
  String? _own;

  /// Asks once more for the token of a new one, when the server may have made it without us hearing of that. It has ended
  /// [_own] then. The server gives such an answer for some minutes.
  Future<String?> Function()? _askAgain;
  Future<void> _last = Future.value();

  /// Below the name of the person, so it goes when they do.
  static String _keyOf(Account account) => '${account.id}/cast';

  /// For what plays there already, which a new one would end. Null when the server has signed the person out, and the
  /// device had none of its own.
  String? get token => _own ?? _client.token;

  /// The device that the server takes for the one with [token] when that does not say who it is.
  String get deviceId => _own == null ? _client.identity.deviceId : _deviceId;

  /// Makes a new one, and is that of the person where the server makes none: Quick Connect is off, or they may not have
  /// another device. Whoever runs the server sees the device as [name].
  Future<String> renew({required String name}) => _inTurn(() async {
    final created = await _create(name);
    await (created == null ? _end() : _keep(created));
    return token!;
  });

  /// Nothing plays there for them any more, or they sign out.
  Future<void> end() => _inTurn(_end);

  /// Lets a device in that does not exist, the way someone lets in a TV that shows them a code.
  Future<String?> _create(String name) async {
    final ClientIdentity(:client, :version) = _client.identity;
    final device = JellyfinClient(
      route: _client.route,
      identity: ClientIdentity(client: client, version: version, device: name, deviceId: _deviceId),
      transport: _client.transport,
    ).authentication;
    final QuickConnectResult pending;
    try {
      pending = await device.initiateQuickConnect();
    } on RequestRejected catch (error) {
      return _refuse(error);
    }

    Future<String?> ask() async {
      final result = await device.authenticateWithQuickConnect(body: QuickConnectDto.of(secret: pending.secret));
      return result.accessToken;
    }

    try {
      await _client.authentication.authorizeQuickConnect(code: pending.code);
      return await ask();
    } on RequestRejected catch (error) {
      if (error.isUnauthorized) {
        // The server has ended the sign-in of the person, so that is of no use to the device either.
        rethrow;
      }

      return _refuse(error);
    } on Exception {
      _askAgain = ask;
      rethrow;
    }
  }

  String? _refuse(RequestRejected error) {
    _logger.debug('The server makes no sign-in for a Chromecast: $error');
    return null;
  }

  Future<void> _end() async {
    if (_own == null && _askAgain == null) {
      return;
    }

    try {
      if (await _findNewest() case final newest?) {
        await _client.withToken(newest).session.reportSessionEnded();
      }
    } on RequestRejected catch (error) {
      _logger.debug('The sign-in of the Chromecast had ended already: $error');
    } on Exception catch (error) {
      // The next one still ends it.
      return _logger.debug('Could not end the sign-in of the Chromecast: $error');
    }
    await _keep(null);
  }

  Future<String?> _findNewest() async {
    try {
      return await _askAgain?.call() ?? _own;
    } on RequestRejected catch (error) {
      _logger.debug('The server had made no other sign-in for a Chromecast: $error');
      return _own;
    }
  }

  Future<void> _keep(String? token) {
    if (token != null) {
      _onToken?.call(token);
    }
    _own = token;
    _askAgain = null;
    return _store.write(_key, token);
  }

  /// One after the other, so that none gets away that was still being made when the person signed out.
  Future<T> _inTurn<T>(Future<T> Function() work) {
    final turn = _last.then((_) => work());
    _last = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }
}
