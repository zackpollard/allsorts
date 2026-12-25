import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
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
  Account accountOf(UserDto user, {String? token}) =>
      Account.of(user, serverId: server.id, serverName: server.name, token: token);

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
    proof: password.isEmpty ? Proof.none : Proof.password,
  );

  /// Lets in up to [places] people at once. [onLate] hears of those who come when the others are in already.
  QuickConnect quickConnect({int places = 1, void Function(Account account)? onLate}) =>
      QuickConnect._(this, places: places, onLate: onLate);

  Future<Account?> _finish(AuthenticationResult result, {required Proof proof}) =>
      _welcome([_read(result)], proof: proof);

  Account _read(AuthenticationResult result) {
    final user = result.user;
    final token = result.accessToken;
    if (user?.id == null || token == null) {
      throw const FormatException('Sign-in answer is incomplete');
    }

    return accountOf(user!, token: token);
  }

  /// The first of [people] is the one who watches.
  Future<Account?> _welcome(List<Account> people, {required Proof proof}) async {
    if (_isCancelled) {
      await Future.wait(people.map(_sendAway));
      return null;
    }

    _isIn = true;
    final [first, ...others] = people;
    await _accounts.signIn(first, address: server.baseUrl, proof: proof, others: others);
    return first;
  }

  Future<void> _sendAway(Account account) async {
    if (_accounts.find(account.id) == null) {
      await _client.withToken(account.token).session.reportSessionEnded().onError<ApiException>((_, _) {});
    }
    // The server has already ended an earlier sign-in of the same person here.
    await _accounts.update(account, (known) => known.copyWith(token: () => account.token));
  }
}

/// Shows numbers until people are let in with them on another device. Each number is for one of them.
///
/// Whoever types a number, or opens the page of the server, has the first one. Whoever has them all from a QR code uses
/// that one last, see [LettingIn]. So once it is used, everybody is in.
class QuickConnect {
  QuickConnect._(this._signIn, {required int places, required void Function(Account account)? onLate})
    : _places = places,
      _onLate = onLate;

  final SignIn _signIn;
  final int _places;
  final void Function(Account account)? _onLate;

  /// The one to be typed. Null until the server has said it.
  final code = Observable<String?>(null);

  /// All of them, with that one first. Empty until the server has said each of them or refused it.
  final codes = Observable<List<String>>(const []);

  /// Who is in while this still waits for others, or shows who came.
  final arrived = Observable<List<Account>>(const []);

  var _all = <QuickConnectResult>[];

  /// Those that nobody has used yet, and that the server still knows.
  final _open = <QuickConnectResult>{};

  /// Whom each number has let in. Two phones may both do that for the same person.
  final _guests = <QuickConnectResult, Account>{};
  final _isEnough = Completer<void>();

  /// Whether it has let someone in. The page goes away then, but somebody may still come later.
  bool _isIn = false;

  bool get _isCancelled => _signIn._isCancelled && !_isIn;

  /// Waits for nobody else who may come.
  void goOn() => _isEnough.isCompleted ? null : _isEnough.complete();

  /// Returns who is watching now, or null when cancelled. Numbers that expire are replaced by new ones.
  Future<Account?> run() async {
    while (!_isCancelled) {
      await _askForCodes();
      await _receive();
      if (_guests.isNotEmpty) {
        final account = await _signIn._welcome(arrived.value, proof: Proof.code);
        if (account != null) {
          _isIn = true;
          unawaited(_receiveLate());
        }
        return account;
      }
    }
    return null;
  }

  /// The first one is there as soon as the server has said it, whatever becomes of the others.
  Future<void> _askForCodes() async {
    codes.value = const [];
    final api = _signIn._client.authentication;
    final [asked, ...others] = [for (var i = 0; i < _places; i++) api.initiateQuickConnect()];
    final given = others.map(
      (one) => one.then<QuickConnectResult?>((one) => one).onError<ApiException>((_, _) => null),
    );
    final rest = Future.wait(given);
    final first = await asked;
    if (_isCancelled) {
      return;
    }

    code.value = first.code;
    _all = [first, ...(await rest).nonNulls];
    _open
      ..clear()
      ..addAll(_all);
    if (!_isCancelled) {
      codes.value = [for (final one in _all) one.code ?? ''];
    }
  }

  /// Until everybody is in who comes, or the first number has expired.
  Future<void> _receive() async {
    var quiet = Duration.zero;
    while (!_isCancelled && _open.contains(_all.first)) {
      await _pause(quickConnectPollInterval);
      if (_isCancelled) {
        return;
      }

      final before = _guests.length;
      try {
        await _look();
      } on ApiException {
        if (_guests.isEmpty) {
          rethrow;
        }

        // Whoever is in gets in.
        goOn();
      }
      quiet = _guests.length > before ? Duration.zero : quiet + quickConnectPollInterval;
      if (_guests.isNotEmpty && (_isEnough.isCompleted || quiet >= moreGuestsLimit)) {
        break;
      }
    }
    if (arrived.value.length > 1) {
      await _pause(welcomeDelay);
    }
  }

  /// Somebody else may have let people in with the same QR code at that moment.
  Future<void> _receiveLate() async {
    final known = {..._guests.keys};
    final here = {for (final account in arrived.value) account.id};
    for (var time = Duration.zero; time < lateGuestLimit && _open.isNotEmpty; time += lateGuestInterval) {
      await _signIn._wait(lateGuestInterval);
      try {
        await _look();
      } on ApiException {
        return;
      }

      for (final one in _all.where((one) => _guests.containsKey(one) && known.add(one))) {
        final account = _guests[one]!;
        await _signIn._accounts.add(account);
        if (here.add(account.id)) {
          _onLate?.call(account);
        }
      }
    }
  }

  Future<void> _pause(Duration duration) =>
      _isCancelled ? Future.value() : Future.any([_signIn._wait(duration), _isEnough.future]);

  /// Lets in whoever was approved since the last time. While nobody was, it is enough to ask about the two numbers that
  /// are used before the others.
  Future<void> _look() async {
    final api = _signIn._client.authentication;
    var count = 2;
    int before;
    do {
      before = _guests.length;
      final asked = [..._open.take(count)];
      final states = await Future.wait([
        for (final one in asked) _ask(one, () => api.getQuickConnectState(secret: one.secret ?? '')),
      ]);
      // One after the other: the server only keeps the last sign-in of somebody who comes twice.
      for (final (index, one) in asked.indexed) {
        if (!_isCancelled && (states[index]?.authenticated ?? false)) {
          await _ask(one, () => _enter(one));
        }
      }
      count = _all.length;
    } while (_guests.length > before);
  }

  Future<void> _enter(QuickConnectResult one) async {
    final account = _signIn._read(
      await _signIn._client.authentication.authenticateWithQuickConnect(body: QuickConnectDto.of(secret: one.secret)),
    );
    _open.remove(one);
    _guests
      ..updateAll((_, known) => known.id == account.id ? account : known)
      ..[one] = account;
    arrived.value = [
      ...{for (final one in _all) _guests[one]}.nonNulls,
    ];
  }

  /// What the server says to a [question] about [one]. Null when it says nothing, or no longer knows it.
  Future<T?> _ask<T>(QuickConnectResult one, Future<T> Function() question) async {
    try {
      return await question();
    } on ServerUnreachable {
      return null;
    } on RequestRejected catch (error) {
      if (error.statusCode != 404) {
        rethrow;
      }

      _open.remove(one);
      return null;
    }
  }
}
