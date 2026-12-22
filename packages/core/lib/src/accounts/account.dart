import 'dart:convert';

import '../constants.dart';
import '../observable.dart';
import '../ports.dart';
import 'server_connector.dart';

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
      token = json['token'] as String?,
      imageTag = json['imageTag'] as String?,
      pin = json['pin'] as String?;

  final String serverId;
  final String serverName;
  final Uri baseUrl;
  final String userId;
  final String userName;

  /// Null once the server has ended the sign-in. The person stays, to sign in again.
  final String? token;

  /// Names the profile picture's version. Null when there is no picture.
  final String? imageTag;

  /// Keeps others in the house out of this profile. It is a latch, not a lock:
  /// it is stored beside the token, which is what really opens the account.
  final String? pin;

  String get id => '$serverId/$userId';

  bool get isSignedOut => token == null;

  Account copyWith({
    String? serverName,
    Uri? baseUrl,
    String? userName,
    String? Function()? token,
    String? Function()? imageTag,
    String? Function()? pin,
  }) => Account(
    serverId: serverId,
    serverName: serverName ?? this.serverName,
    baseUrl: baseUrl ?? this.baseUrl,
    userId: userId,
    userName: userName ?? this.userName,
    token: token == null ? this.token : token(),
    imageTag: imageTag == null ? this.imageTag : imageTag(),
    pin: pin == null ? this.pin : pin(),
  );

  Map<String, Object> toJson() => {
    'serverId': serverId,
    'serverName': serverName,
    'baseUrl': '$baseUrl',
    'userId': userId,
    'userName': userName,
    'token': ?token,
    'imageTag': ?imageTag,
    'pin': ?pin,
  };
}

/// Why nobody may be there: the app is out of sight, or in view with nobody touching the remote.
enum Absence { outOfSight, idle }

/// The people signed in on this device, and who is using it now.
class AccountStore {
  AccountStore(this._store, {bool Function()? isAskingWho, DateTime Function() now = DateTime.now})
    : _isAskingWho = isAskingWho ?? (() => false),
      _now = now {
    all = Observable(_readAccounts());
    final last = this.last;
    final needsAnswer = last != null && (last.isSignedOut || last.pin != null || _isOneOfSeveral);
    active.value = needsAnswer ? null : last;
  }

  static const _accountsKey = 'accounts';
  static const _lastKey = 'active_account';

  final KeyValueStore _store;
  final bool Function() _isAskingWho;
  final DateTime Function() _now;
  final active = Observable<Account?>(null);
  late final Observable<List<Account>> all;

  /// Since when nobody may be there.
  final _absences = <Absence, DateTime>{};

  /// When something last stopped playing.
  DateTime? _playedUntil;

  /// When this app last opened another one.
  DateTime? _sentAway;
  bool _isOnErrand = false;

  /// Whether who is watching is a question at all.
  bool get _isOneOfSeveral => _isAskingWho() && all.value.length > 1;

  /// Who used the app most recently, if they are still signed in. Else the only one there is.
  Account? get last => find(_store.read(_lastKey)) ?? (all.value.length == 1 ? all.value.single : null);

  Account? find(String? id) => all.value.where((account) => account.id == id).firstOrNull;

  /// Replaces an earlier sign-in of the same person, whose token the server has revoked.
  ///
  /// [isProven] says a password or an approved code showed who this is, which lets them in without
  /// their PIN. It also clears a PIN they forgot, unless they are here because the server signed them
  /// out. Anyone can sign in without a password, so then the PIN is asked for.
  Future<void> signIn(Account account, {bool isProven = false}) {
    final known = find(account.id);
    final hasForgotten = isProven && !(known?.isSignedOut ?? false);
    final kept = hasForgotten ? account : account.copyWith(pin: () => known?.pin);
    all.value = List.unmodifiable([
      for (final other in all.value) other.id == account.id ? kept : other,
      if (known == null) kept,
    ]);
    active.value = isProven || kept.pin == null ? kept : null;
    return Future.wait([_store.write(_accountsKey, jsonEncode(all.value)), _store.write(_lastKey, kept.id)]);
  }

  /// Null asks who is watching. Ignores someone who was signed out while they entered their PIN.
  Future<void> activate(Account? account) async {
    final known = find(account?.id);
    if (account != null && (known == null || known.isSignedOut)) {
      return;
    }

    active.value = known;
    if (known != null) {
      await _store.write(_lastKey, known.id);
    }
  }

  /// Nobody may be there from now on.
  void leave(Absence absence) {
    final now = _now();
    _absences[absence] = now;
    if (absence == Absence.outOfSight) {
      _isOnErrand = _isWithin(errandStartLimit, _sentAway, now);
      _sentAway = null;
    }
  }

  /// This app opens another one now, for whoever is watching. They come back from there.
  void sendAway() => _sentAway = _now();

  /// The other app did not open, so whoever leaves now, or has left meanwhile, went by themselves.
  void keepHere() {
    _sentAway = null;
    _isOnErrand = false;
  }

  /// Something has stopped playing. That says nothing about who is there, so it is no end of an [Absence].
  void notePlayed() => _playedUntil = _now();

  /// Someone is there. After a while it may be someone else, so this asks who is watching, as at the start. Returns
  /// whether it does. While something plays, and shortly after, whoever put it on is taken to be there for much longer.
  bool comeBack(Absence absence, {bool isPlaying = false}) {
    final since = _absences.remove(absence);
    final person = find(active.value?.id);
    if (since == null || person == null) {
      return false;
    }

    final now = _now();
    if (absence == Absence.outOfSight && _isOnErrand && _isWithin(errandLimit, since, now)) {
      leave(Absence.idle);
      return false;
    }

    final hasPlayed = isPlaying || _isWithin(visitLimit, _playedUntil, now);
    final limit = switch (absence) {
      Absence.outOfSight when person.pin != null => lockedReturnLimit,
      Absence.outOfSight when _isOneOfSeveral => visitLimit,
      Absence.idle when person.pin != null => hasPlayed ? playingVisitLimit : visitLimit,
      _ => null,
    };
    if (limit == null || _isWithin(limit, since, now)) {
      return false;
    }

    active.value = null;
    return true;
  }

  static bool _isWithin(Duration limit, DateTime? since, DateTime now) =>
      since != null && now.difference(since) < limit;

  /// Keeps new facts about someone signed in. Works on what is known now, not on the older [account].
  Future<void> update(Account account, Account Function(Account account) change) =>
      _setAll([for (final other in all.value) other.id == account.id ? change(other) : other]);

  /// Remembers that the server has ended a sign-in, unless there is a newer one.
  Future<void> expire(String token) =>
      _setAll([for (final other in all.value) other.token == token ? other.copyWith(token: () => null) : other]);

  /// Everyone on [server] reaches it at its new address from now on. Whoever is watching only does after [startOver],
  /// because that takes the screens with it.
  Future<void> moveServer(ServerInfo server) => _setAll([
    for (final other in all.value)
      other.serverId == server.id ? other.copyWith(serverName: server.name, baseUrl: server.baseUrl) : other,
  ]);

  /// Lets whoever is watching go to where their server is now, if it has moved.
  void startOver() {
    final known = find(active.value?.id);
    if (known?.baseUrl != active.value?.baseUrl) {
      active.value = known;
    }
  }

  /// Also forgets what they chose and searched for on this device.
  Future<void> remove(Account account) => Future.wait([
    _setAll([...all.value.where((other) => other.id != account.id)]),
    _store.removeAll('${account.id}/'),
  ]);

  /// Whoever is watching starts over with another sign-in, and leaves without one.
  Future<void> _setAll(List<Account> accounts) {
    all.value = List.unmodifiable(accounts);
    final known = find(active.value?.id);
    if (known?.token != active.value?.token) {
      active.value = (known?.isSignedOut ?? true) ? null : known;
    }
    return _store.write(_accountsKey, jsonEncode(accounts));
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
