import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/account.dart';
import '../ports.dart';

/// What a Chromecast shows the server so that it may play for someone. It gets a sign-in of its own where it can, which
/// ends without theirs.
///
/// There is never more than one for a person on this device: the server ends the last one when it makes the next.
class CastSignIn {
  /// [client] is signed in as [account].
  CastSignIn({
    required JellyfinClient client,
    required Account account,
    required KeyValueStore store,
    required Logger logger,
  }) : _client = client,
       _deviceId = '${client.identity.deviceId}-cast-${account.userId}',
       _key = _keyOf(account),
       _own = store.read(_keyOf(account)),
       _store = store,
       _logger = logger;

  final JellyfinClient _client;
  final String _deviceId;
  final String _key;
  final KeyValueStore _store;
  final Logger _logger;

  /// Known from the start, because the server still has to hear of it when the store has forgotten the person.
  String? _own;
  Future<void> _last = Future.value();

  /// Below the name of the person, so it goes when they do.
  static String _keyOf(Account account) => '${account.id}/cast';

  /// For what plays there already, which a new one would end.
  String get token => _own ?? _client.token!;

  /// Makes a new one, and is that of the person where the server makes none: Quick Connect is off, or they may not have
  /// another device. Whoever runs the server sees the device as [name].
  Future<String> renew({required String name}) => _inTurn(() async {
    final created = await _create(name);
    await (created == null ? _end() : _keep(created));
    return token;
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

    try {
      await _client.authentication.authorizeQuickConnect(code: pending.code);
      final result = await device.authenticateWithQuickConnect(body: QuickConnectDto.of(secret: pending.secret));
      return result.accessToken;
    } on RequestRejected catch (error) {
      if (error.isUnauthorized) {
        // The server has ended the sign-in of the person, so that is of no use to the device either.
        rethrow;
      }

      return _refuse(error);
    }
  }

  String? _refuse(RequestRejected error) {
    _logger.debug('The server makes no sign-in for a Chromecast: $error');
    return null;
  }

  Future<void> _end() async {
    final own = _own;
    if (own == null) {
      return;
    }

    try {
      await _client.withToken(own).session.reportSessionEnded();
    } on RequestRejected catch (error) {
      _logger.debug('The sign-in of the Chromecast had ended already: $error');
    } on ServerUnreachable catch (error) {
      // The next one still ends it.
      return _logger.debug('Could not end the sign-in of the Chromecast: $error');
    }
    await _keep(null);
  }

  Future<void> _keep(String? token) {
    _own = token;
    return _store.write(_key, token);
  }

  /// One after the other, so that none gets away that was still being made when the person signed out.
  Future<T> _inTurn<T>(Future<T> Function() work) {
    final turn = _last.then((_) => work());
    _last = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }
}
