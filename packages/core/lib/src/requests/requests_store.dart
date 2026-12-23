import 'dart:convert';

import '../accounts/account.dart';
import '../ports.dart';

/// Remembers on this device where the service of each Jellyfin server is, and who is signed in there. What belongs to
/// someone goes with them, because it is kept below their name.
class RequestsStore {
  const RequestsStore(this._store);

  final KeyValueStore _store;

  static String _serverKey(String serverId) => 'requests/$serverId';

  static String _personKey(String accountId) => '$accountId/requests';

  Uri? addressOf(String serverId) => switch (_read(_serverKey(serverId))['url']) {
    final String url => Uri.tryParse(url),
    _ => null,
  };

  Future<void> setAddress(String serverId, Uri url) => _store.write(_serverKey(serverId), jsonEncode({'url': '$url'}));

  /// Also ends it for each of [accounts]. Who did not want it before still does not, should it be there again.
  Future<void> forgetServer(String serverId, {Iterable<Account> accounts = const []}) => Future.wait([
    _store.write(_serverKey(serverId), null),
    for (final account in accounts) forget(account.id, isOff: isOff(account.id)),
  ]);

  /// Null when there is none for [url], so that it never goes to another address.
  String? cookieOf(String accountId, {required Uri url}) => switch (_read(_personKey(accountId))) {
    {'url': final String known, 'cookie': final String cookie} when known == '$url' => cookie,
    _ => null,
  };

  /// Whether this person was signed in, wherever that was.
  bool hasSession(String accountId) => _read(_personKey(accountId))['cookie'] is String;

  Future<void> setCookie(String accountId, String cookie, {required Uri url}) =>
      _store.write(_personKey(accountId), jsonEncode({'url': '$url', 'cookie': cookie}));

  /// Whether this person said they do not want it.
  bool isOff(String accountId) => _read(_personKey(accountId))['isOff'] == true;

  /// Forgets the session, and with [isOff] also signs in by itself no more.
  Future<void> forget(String accountId, {bool isOff = false}) =>
      _store.write(_personKey(accountId), isOff ? jsonEncode({'isOff': true}) : null);

  /// What cannot be read counts as nothing: connecting again is easy.
  Map<String, Object?> _read(String key) {
    try {
      return switch (jsonDecode(_store.read(key) ?? 'null')) {
        final Map<String, Object?> values => values,
        _ => const {},
      };
    } on FormatException {
      return const {};
    }
  }
}
