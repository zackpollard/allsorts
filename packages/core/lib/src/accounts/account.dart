import 'dart:async';
import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../ports.dart';
import 'known_addresses.dart';
import 'server_connector.dart';

class Account {
  const Account({
    required this.serverId,
    required this.serverName,
    required this.userId,
    required this.userName,
    required this.token,
    this.imageTag,
    this.pin,
    this.isPinAlwaysAsked = false,
  });

  /// A [user] of a server, who is signed in when there is a [token].
  Account.of(UserDto user, {required this.serverId, required this.serverName, this.token})
    : userId = user.id!,
      userName = user.name ?? '',
      imageTag = user.primaryImageTag,
      pin = null,
      isPinAlwaysAsked = false;

  Account.fromJson(Map<String, Object?> json)
    : serverId = json['serverId']! as String,
      serverName = json['serverName']! as String,
      userId = json['userId']! as String,
      userName = json['userName']! as String,
      token = json['token'] as String?,
      imageTag = json['imageTag'] as String?,
      pin = json['pin'] as String?,
      isPinAlwaysAsked = json['isPinAlwaysAsked'] as bool? ?? false;

  final String serverId;
  final String serverName;
  final String userId;
  final String userName;

  /// Null once the server has ended the sign-in. The person stays, to sign in again.
  final String? token;

  /// Names the profile picture's version. Null when there is no picture.
  final String? imageTag;

  /// Keeps others in the house out of this profile. It is a latch, not a lock:
  /// it is stored beside the token, which is what really opens the account.
  final String? pin;

  /// Whether their PIN keeps others out of a device that is [DeviceUse.carried] as well, and not only out of a change to
  /// them. On one that is shared that goes for everybody with a PIN.
  final bool isPinAlwaysAsked;

  String get id => '$serverId/$userId';

  bool get isSignedOut => token == null;

  Account copyWith({
    String? serverName,
    String? userName,
    String? Function()? token,
    String? Function()? imageTag,
    String? Function()? pin,
    bool? isPinAlwaysAsked,
  }) => Account(
    serverId: serverId,
    serverName: serverName ?? this.serverName,
    userId: userId,
    userName: userName ?? this.userName,
    token: token == null ? this.token : token(),
    imageTag: imageTag == null ? this.imageTag : imageTag(),
    pin: pin == null ? this.pin : pin(),
    isPinAlwaysAsked: isPinAlwaysAsked ?? this.isPinAlwaysAsked,
  );

  Map<String, Object> toJson() => {
    'serverId': serverId,
    'serverName': serverName,
    'userId': userId,
    'userName': userName,
    'token': ?token,
    'imageTag': ?imageTag,
    'pin': ?pin,
    if (isPinAlwaysAsked) 'isPinAlwaysAsked': true,
  };
}

/// Whose a device is.
enum DeviceUse {
  /// It belongs to a room, and whoever comes in uses it next.
  shared,

  /// Somebody has it with them, and puts it away and takes it out again many times a day. Nobody else is taken to have it
  /// unless they say so, and what plays goes on in the pocket.
  carried,
}

/// What somebody has to say before they see anything of whoever was there last.
enum WatcherQuestion { who, pin }

/// What shows that somebody who signs in is who they say.
enum Proof {
  /// They have no password, so it can be anyone.
  none,

  /// They were let in on another device. They did that themselves, or an administrator did it for them.
  code,
  password,
}

/// Why nobody may be there: the app is out of sight, or in view with nobody touching the remote.
enum Absence { outOfSight, idle }

/// The people signed in on this device, and who is using it now.
class AccountStore {
  /// [check] asks whether the server with an ID answers at an address, see [KnownAddresses].
  AccountStore(
    this._store, {
    DeviceUse use = DeviceUse.shared,
    Network? network,
    bool Function()? isAskingWho,
    DateTime Function() now = DateTime.now,
    Future<ServerUnreachable?> Function(Uri address, {required String id})? check,
  }) : _use = use,
       _isAskingWho = isAskingWho ?? (() => false),
       _now = now,
       _check = check ?? ((_, {required id}) async => const ServerUnreachable('Nobody to ask')) {
    all = Observable(_readAccounts());
    final last = this.last;
    if (last != null && !last.isSignedOut) {
      active.value = last;
      _ask(_findQuestion(last, absence: Absence.outOfSight));
      if (question.value == null && active.value != null && last.id != _lastId) {
        // The only one left is here without a word from anybody. If this cannot be kept, their next PIN is asked for once.
        unawaited(activate(last).onError<Exception>((_, _) {}));
      }
    }
    network?.way.listen((way) => way.kind == NetworkKind.none ? null : lookAround());
  }

  static const _accountsKey = 'accounts';
  static const _lastKey = 'active_account';

  final KeyValueStore _store;
  final DeviceUse _use;
  final bool Function() _isAskingWho;
  final DateTime Function() _now;
  final Future<ServerUnreachable?> Function(Uri address, {required String id}) _check;

  /// Those of each server, by its ID. They are the same for everyone here.
  final _addresses = <String, KnownAddresses>{};

  /// Who was here last, or has signed in since then and still has to enter their PIN.
  late String? _lastId = _store.read(_lastKey);

  /// Where servers are or were since the start, also those that nobody uses any more.
  final hosts = <String>{};

  /// With everything that is known of them by now, so this also changes when only their name or their PIN does.
  final active = Observable<Account?>(null);

  /// What is open while somebody is [active] all the same, because what they play goes on: in a pocket, on a TV, in a car.
  /// Only where the device is [DeviceUse.carried]. Pages have to wait for the answer, which is [activate].
  final question = Observable<WatcherQuestion?>(null);

  /// Who is [active] and may be heard, also behind a [question]. Somebody who was never let in here is only there once
  /// they have answered it: they signed in without a password, or are the only one left.
  Account? get present => question.value != null && active.value?.id != _lastId ? null : active.value;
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
  Account? get last => find(_lastId) ?? (all.value.length == 1 ? all.value.single : null);

  /// The way to the server of someone. Null when nobody here is signed in on it any more.
  KnownAddresses? addressesOf(String serverId) => _addresses[serverId];

  Account? find(String? id) => all.value.where((account) => account.id == id).firstOrNull;

  /// Replaces an earlier sign-in of the same person, whose token the server has revoked. The server answered at
  /// [address], which from now on is one of its addresses for everyone here. A secure one stays, though.
  ///
  /// Without a [proof] their PIN is asked for. A password also clears a PIN they forgot, unless they are here because
  /// the server signed them out. A code does not, because somebody else may have let them in.
  ///
  /// The [others] on that server came with them, and keep their PIN as well.
  Future<void> signIn(
    Account account, {
    required Uri address,
    Proof proof = Proof.none,
    List<Account> others = const [],
  }) {
    final known = find(account.id);
    final hasForgotten = proof == Proof.password && !(known?.isSignedOut ?? false);
    final kept = hasForgotten ? account : _keepPin(account);
    final addresses = _addresses[account.serverId] ?? _open(account.serverId, [address]);
    if (address.isScheme('https') || !(addresses.onHostOf(address)?.isScheme('https') ?? false)) {
      addresses.add(address);
    }
    all.value = List.unmodifiable(_with([kept, ...others.map(_keepPin)]));
    final isIn = proof != Proof.none || kept.pin == null;
    _lastId = kept.id;
    active.value = isIn ? kept : null;
    question.value = null;
    // While their PIN is asked for nobody was here last, or the next start would let them in without it.
    return Future.wait([_save(), _store.write(_lastKey, isIn ? kept.id : null)]);
  }

  /// Somebody else is on this device from now on, on a server that is known here. Whoever is watching goes on.
  Future<void> add(Account account) async {
    if (addressesOf(account.serverId) != null) {
      await _setAll(_with([_keepPin(account)]));
    }
  }

  Account _keepPin(Account account) {
    final known = find(account.id);
    return account.copyWith(pin: () => known?.pin, isPinAlwaysAsked: known?.isPinAlwaysAsked);
  }

  /// Everyone here, with [people] in place of what was known of them or after the others.
  List<Account> _with(List<Account> people) => [
    for (final known in all.value) people.where((account) => account.id == known.id).firstOrNull ?? known,
    ...people.where((account) => find(account.id) == null),
  ];

  /// Null asks who is watching. Ignores someone who was signed out while they entered their PIN.
  Future<void> activate(Account? account) async {
    final known = find(account?.id);
    if (account != null && (known == null || known.isSignedOut)) {
      return;
    }

    _lastId = known?.id ?? _lastId;
    active.value = known;
    question.value = null;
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

  /// The other app did not open, or they are back from it. So whoever leaves now, or has left meanwhile, went by
  /// themselves.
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
    final person = active.value;
    if (since == null || person == null) {
      return false;
    }

    final now = _now();
    if (absence == Absence.outOfSight && _isOnErrand && _isWithin(errandLimit, since, now)) {
      leave(Absence.idle);
      return false;
    }

    final hasPlayed = isPlaying || _isWithin(visitLimit, _playedUntil, now);
    final question = _findQuestion(person, absence: absence, away: now.difference(since), hasPlayed: hasPlayed);
    _ask(question);
    return question != null;
  }

  /// What has to be answered after [person] was [away], or null for nothing. Without a time the app has just started,
  /// which counts as long enough.
  WatcherQuestion? _findQuestion(Account person, {required Absence absence, Duration? away, bool hasPlayed = false}) {
    bool isDue(Duration limit) => away == null || away >= limit;
    final hasPin = person.pin != null;
    if (_use == DeviceUse.carried) {
      return switch (absence) {
        Absence.idle => null,
        // Whoever is chosen is asked for their PIN then, so this is never followed by the other.
        _ when _isOneOfSeveral && isDue(visitLimit) => WatcherQuestion.who,
        // Someone can also be the only one left without having been here.
        _ when hasPin && (person.isPinAlwaysAsked || person.id != _lastId) && isDue(lockedReturnLimit) =>
          WatcherQuestion.pin,
        _ => null,
      };
    }

    final limit = switch (absence) {
      Absence.outOfSight when hasPin => lockedReturnLimit,
      Absence.outOfSight when _isOneOfSeveral => visitLimit,
      Absence.idle when hasPin => hasPlayed ? playingVisitLimit : visitLimit,
      _ => null,
    };
    return limit != null && isDue(limit) ? WatcherQuestion.who : null;
  }

  /// Where the device is shared, this ends what the last one was doing.
  void _ask(WatcherQuestion? asked) {
    if (asked == null) {
      return;
    }

    if (_use == DeviceUse.shared) {
      active.value = null;
    } else if (question.value != WatcherQuestion.who) {
      question.value = asked;
    }
  }

  static bool _isWithin(Duration limit, DateTime? since, DateTime now) =>
      since != null && now.difference(since) < limit;

  /// Keeps new facts about someone signed in. Works on what is known now, not on the older [account].
  Future<void> update(Account account, Account Function(Account account) change) =>
      _setAll([for (final other in all.value) other.id == account.id ? change(other) : other]);

  /// Remembers that the server has ended a sign-in, unless there is a newer one.
  Future<void> expire(String token) =>
      _setAll([for (final other in all.value) other.token == token ? other.copyWith(token: () => null) : other]);

  /// Everyone on [server] reaches it at its new address from now on.
  Future<void> moveServer(ServerInfo server) {
    _addresses[server.id]?.moveTo(server.baseUrl);
    return _setAll([
      for (final other in all.value) other.serverId == server.id ? other.copyWith(serverName: server.name) : other,
    ]);
  }

  /// This device may have been taken elsewhere, where other addresses lead to the servers.
  void lookAround() {
    for (final addresses in _addresses.values) {
      addresses.lookAround();
    }
  }

  /// Also forgets what they chose and searched for on this device.
  Future<void> remove(Account account) => Future.wait([
    _setAll([...all.value.where((other) => other.id != account.id)]),
    _store.removeAll('${account.id}/'),
  ]);

  /// Whoever is watching leaves without a sign-in.
  Future<void> _setAll(List<Account> accounts) {
    all.value = List.unmodifiable(accounts);
    final known = find(active.value?.id);
    active.value = (known?.isSignedOut ?? true) ? null : known;
    question.value = active.value == null ? null : question.value;
    final servers = {for (final account in accounts) account.serverId};
    _addresses.removeWhere((id, _) => !servers.contains(id));
    return _save();
  }

  /// The one in use goes by the name it had when there was only one.
  Future<void> _save() => _store.write(
    _accountsKey,
    jsonEncode([
      for (final account in all.value)
        {...account.toJson(), ..._writeAddresses(_addresses[account.serverId]!.all.value)},
    ]),
  );

  static Map<String, Object> _writeAddresses(List<Uri> addresses) => {
    'baseUrl': '${addresses.first}',
    if (addresses.length > 1) 'otherUrls': [for (final address in addresses.skip(1)) '$address'],
  };

  static List<Uri> _readAddresses(Map<String, Object?> json) => [
    for (final address in [json['baseUrl'], ...?json['otherUrls'] as List<Object?>?]) Uri.parse(address! as String),
  ];

  List<Account> _readAccounts() {
    try {
      final last = _store.read(_lastKey);
      final accounts = <Account>[];
      final addresses = <String, List<Uri>>{};
      for (final stored in jsonDecode(_store.read(_accountsKey) ?? '[]') as List<Object?>) {
        final json = stored! as Map<String, Object?>;
        final account = Account.fromJson(json);
        accounts.add(account);
        // Before servers had several addresses, everyone had one of their own. The one used last counts.
        final known = addresses[account.serverId] ??= [];
        known.insertAll(account.id == last ? 0 : known.length, _readAddresses(json));
      }
      addresses.forEach(_open);
      return List.unmodifiable(accounts);
    } on Object {
      // Settings cut short by a power loss: signing in again beats never starting.
      return const [];
    }
  }

  KnownAddresses _open(String serverId, List<Uri> addresses) {
    final known = KnownAddresses(addresses, check: (address) => _check(address, id: serverId));
    _addresses[serverId] = known;
    void note(List<Uri> all) => hosts.addAll(all.map((address) => address.host));
    note(addresses);
    known.all.listen((all) {
      note(all);
      // If this cannot be kept, it only takes a moment longer to find the server next time.
      unawaited(_save().onError<Exception>((_, _) {}));
    });
    return known;
  }
}
