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
    this.imageTag,
    this.pin,
  });

  Account.fromJson(Map<String, Object?> json)
    : serverId = json['serverId']! as String,
      serverName = json['serverName']! as String,
      baseUrl = Uri.parse(json['baseUrl']! as String),
      userId = json['userId']! as String,
      userName = json['userName']! as String,
      token = json['token']! as String,
      imageTag = json['imageTag'] as String?,
      pin = json['pin'] as String?;

  final String serverId;
  final String serverName;
  final Uri baseUrl;
  final String userId;
  final String userName;
  final String token;

  /// Names the profile picture's version. Null when there is no picture.
  final String? imageTag;

  /// Keeps others in the house out of this profile. It is a latch, not a lock:
  /// it is stored beside the token, which is what really opens the account.
  final String? pin;

  String get id => '$serverId/$userId';

  Account copyWith({String? userName, String? token, String? Function()? imageTag, String? Function()? pin}) => Account(
    serverId: serverId,
    serverName: serverName,
    baseUrl: baseUrl,
    userId: userId,
    userName: userName ?? this.userName,
    token: token ?? this.token,
    imageTag: imageTag == null ? this.imageTag : imageTag(),
    pin: pin == null ? this.pin : pin(),
  );

  Map<String, Object> toJson() => {
    'serverId': serverId,
    'serverName': serverName,
    'baseUrl': '$baseUrl',
    'userId': userId,
    'userName': userName,
    'token': token,
    'imageTag': ?imageTag,
    'pin': ?pin,
  };
}

/// The people signed in on this device, and who is using it now.
class AccountStore {
  AccountStore(this._store, {bool isAskingWho = false}) : active = Observable(null) {
    all = Observable(_readAccounts());
    final last = this.last;
    final needsAnswer = last != null && ((isAskingWho && all.value.length > 1) || last.pin != null);
    active.value = needsAnswer ? null : last;
  }

  static const _accountsKey = 'accounts';
  static const _lastKey = 'active_account';

  final KeyValueStore _store;
  final Observable<Account?> active;
  late final Observable<List<Account>> all;

  /// Who used the app most recently, if they are still signed in. Else the only one there is.
  Account? get last => find(_store.read(_lastKey)) ?? (all.value.length == 1 ? all.value.single : null);

  Account? find(String? id) => all.value.where((account) => account.id == id).firstOrNull;

  /// Replaces an earlier sign-in of the same person, whose token the server has revoked.
  ///
  /// [isProven] says a password or an approved code showed who this is, which also clears a PIN they
  /// forgot. Anyone can sign in without a password, so then the PIN stays and is asked for.
  Future<void> signIn(Account account, {bool isProven = false}) async {
    final known = find(account.id);
    final kept = isProven ? account : account.copyWith(pin: () => known?.pin);
    await _setAll([for (final other in all.value) other.id == account.id ? kept : other, if (known == null) kept]);
    await _store.write(_lastKey, kept.id);
    active.value = kept.pin == null ? kept : null;
  }

  /// Null asks who is watching. Ignores someone who was signed out while they entered their PIN.
  Future<void> activate(Account? account) async {
    final known = find(account?.id);
    if (account != null && known == null) {
      return;
    }

    if (known != null) {
      await _store.write(_lastKey, known.id);
    }
    active.value = known;
  }

  /// Keeps new facts about someone signed in. Works on what is known now, not on the older [account].
  Future<void> update(Account account, Account Function(Account account) change) =>
      _setAll([for (final other in all.value) other.id == account.id ? change(other) : other]);

  Future<void> remove(Account account) async {
    await _setAll([...all.value.where((other) => other.id != account.id)]);
    if (active.value?.id == account.id) {
      await activate(null);
    }
  }

  Future<void> _setAll(List<Account> accounts) async {
    all.value = List.unmodifiable(accounts);
    await _store.write(_accountsKey, jsonEncode(accounts));
  }

  List<Account> _readAccounts() {
    try {
      final stored = jsonDecode(_store.read(_accountsKey) ?? '[]') as List<Object?>;
      return List.unmodifiable([for (final json in stored) Account.fromJson(json! as Map<String, Object?>)]);
    } on Object {
      // Settings cut short by a power loss: signing in again beats never starting.
      return const [];
    }
  }
}
