import 'package:jellyfin_api/jellyfin_api.dart';

import '../observable.dart';
import '../ports.dart';
import 'account.dart';
import 'device_request.dart';
import 'own_account.dart';

/// The number was used already, or the device no longer waits for anybody with it.
class CodeGone implements Exception {
  const CodeGone();
}

/// Lets people in on another device. Whoever is signed in here does that for themselves. An administrator can do it for
/// everybody on the server.
class LettingIn {
  /// The server of the [request] is that with the [serverId]. [clientOf] asks it in the name of somebody, at the address
  /// where it is from here.
  LettingIn({
    required this.request,
    required String serverId,
    required AccountStore accounts,
    required JellyfinClient Function(Account account) clientOf,
    required Logger logger,
    this.wantedId,
  }) : _clientOf = clientOf,
       _logger = logger,
       _watcher = accounts.active.value,
       here = _findHere(accounts, serverId);

  final DeviceRequest request;

  /// The user ID of somebody on that server who was chosen before this. Null when nobody was.
  final String? wantedId;
  final JellyfinClient Function(Account account) _clientOf;
  final Logger _logger;
  final Account? _watcher;

  /// Those on this device whom the server knows, with whoever is watching first.
  final List<Account> here;

  /// Who was let in so far, in the order in which it happened.
  final arrived = <Account>[];

  /// Who most likely wants to be in: whoever was chosen for that, who may be there only after a [look]. Else whoever is
  /// watching, or the only one there is. Null when it could be anyone, or when they have to say first that it is them.
  Account? get likely => switch (here) {
    _ when wantedId != null => [
      ...here,
      ...others.value,
    ].where((account) => account.userId == wantedId && !isLocked(account)).firstOrNull,
    [final first, ...] when first.id == _watcher?.id => first,
    [final only] when !isLocked(only) => only,
    _ => null,
  };

  /// Everybody else on the server. Empty while no administrator is among those here who have shown that it is them.
  final others = Observable<List<Account>>(const []);

  Account? _administrator;

  /// How many can be let in at once.
  int get places => request.codes.length;

  /// Whether [account] still has to enter their PIN before anything is done in their name.
  bool isLocked(Account account) => account.pin != null && account.id != _watcher?.id;

  static List<Account> _findHere(AccountStore accounts, String serverId) {
    final watcher = accounts.active.value;
    return [
      for (final account in accounts.all.value)
        if (account.serverId == serverId && !account.isSignedOut) account,
    ]..sort((one, other) => (one.id == watcher?.id ? 0 : 1) - (other.id == watcher?.id ? 0 : 1));
  }

  /// Finds out who else there is, for those here who have no PIN to enter.
  Future<void> look() => Future.wait([
    for (final account in here)
      if (!isLocked(account)) lookFor(account),
  ]);

  /// The same for [account], who has shown that it is them.
  Future<void> lookFor(Account account) async {
    final client = _clientOf(account);
    try {
      final user = await client.user.getCurrentUser();
      if (_administrator != null || !(user.policy?.isAdministrator ?? false)) {
        return;
      }

      _administrator = account;
      final people = await OwnAccount(client: client, userId: account.userId).getPeople();
      final known = {for (final account in here) account.userId};
      others.value = [
        for (final person in people)
          if (!known.contains(person.id))
            Account.of(person, serverId: account.serverId, serverName: account.serverName),
      ];
    } on ApiException catch (error) {
      _logger.debug('Unknown who else is on the server: $error');
    }
  }

  /// Lets in [people], no more than there are [places]. The first of them is the one who watches there. Returns why somebody
  /// is not in, for each of those who are not.
  ///
  /// The device takes the first number as a sign that everybody is in, so whoever has that one comes last. The others are
  /// used in their order and none is left out, because it looks only at the first two that nobody has used.
  Future<Map<Account, Exception>> letIn(List<Account> people) async {
    final failures = <Account, Exception>{};
    final left = request.codes.skip(1).toList();
    final [first, ...others] = people;
    for (final account in [...others, first]) {
      if (account == first) {
        left.insert(0, request.codes.first);
      }
      try {
        await _letIn(account, left);
        arrived.add(account);
      } on Exception catch (error) {
        failures[account] = error;
      }
    }
    return failures;
  }

  /// Takes the number that it uses out of those that are [left], and those that somebody else has used with the same QR code.
  Future<void> _letIn(Account account, List<String> left) async {
    // Whoever has no sign-in here goes by the word of the administrator.
    final own = OwnAccount(client: _clientOf(account.isSignedOut ? _administrator! : account), userId: account.userId);
    while (left.isNotEmpty) {
      final answer = await own.approveDevice(left.first);
      left.removeAt(0);
      if (answer == CodeAnswer.approved) {
        return;
      }
    }
    throw const CodeGone();
  }
}
