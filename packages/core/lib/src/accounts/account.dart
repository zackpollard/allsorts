import 'dart:convert';

import '../observable.dart';
import '../ports.dart';

class Account {
  const Account({
    required this.serverId,
    required this.serverName,
    required this.baseUrl,
    required this.userId,
    required this.userName,
    required this.token,
  });

  Account.fromJson(Map<String, Object?> json)
    : serverId = json['serverId']! as String,
      serverName = json['serverName']! as String,
      baseUrl = Uri.parse(json['baseUrl']! as String),
      userId = json['userId']! as String,
      userName = json['userName']! as String,
      token = json['token']! as String;

  final String serverId;
  final String serverName;
  final Uri baseUrl;
  final String userId;
  final String userName;
  final String token;

  String get id => '$serverId/$userId';

  Map<String, Object> toJson() => {
    'serverId': serverId,
    'serverName': serverName,
    'baseUrl': '$baseUrl',
    'userId': userId,
    'userName': userName,
    'token': token,
  };
}

/// The people signed in on this device, and who is using it now.
class AccountStore {
  AccountStore(this._store) : active = Observable(null) {
    final activeId = _store.read(_activeKey);
    _accounts = _readAccounts();
    active.value = _accounts.where((account) => account.id == activeId).firstOrNull;
  }

  static const _accountsKey = 'accounts';
  static const _activeKey = 'active_account';

  final KeyValueStore _store;
  final Observable<Account?> active;
  late List<Account> _accounts;

  List<Account> get all => List.unmodifiable(_accounts);

  /// Replaces an earlier sign-in of the same person, whose token the server has revoked.
  Future<void> signIn(Account account) async {
    _accounts = [..._accounts.where((other) => other.id != account.id), account];
    await _writeAccounts();
    await activate(account);
  }

  Future<void> activate(Account? account) async {
    await _store.write(_activeKey, account?.id);
    active.value = account;
  }

  Future<void> remove(Account account) async {
    _accounts = [..._accounts.where((other) => other.id != account.id)];
    await _writeAccounts();
    if (active.value?.id == account.id) {
      await activate(null);
    }
  }

  Future<void> _writeAccounts() => _store.write(_accountsKey, jsonEncode(_accounts));

  List<Account> _readAccounts() {
    try {
      final stored = jsonDecode(_store.read(_accountsKey) ?? '[]') as List<Object?>;
      return [for (final json in stored) Account.fromJson(json! as Map<String, Object?>)];
    } on Object {
      // Settings cut short by a power loss: signing in again beats never starting.
      return const [];
    }
  }
}
