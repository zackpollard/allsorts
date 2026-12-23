import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/account.dart';
import '../accounts/own_account.dart';
import '../accounts/profile.dart';
import '../accounts/server_address.dart';
import '../constants.dart';
import '../observable.dart';
import '../once.dart';
import '../ports.dart';
import 'requests_store.dart';
import 'seerr_client.dart';

/// Whether someone may be signed in at [url] without being asked. Whoever answers there can hand over a code of their own
/// making, and approving it gives them that person's account. So only on the host of the server, and never less protected
/// than the server is.
bool isBeside(Uri server, Uri url) => url.host == server.host && (url.isScheme('https') || !server.isScheme('https'));

/// Asks at all [candidates] at once and returns the first in their order where the service is. Throws the [SeerrRefused]
/// that says most.
Future<SeerrFacts> findSeerr(ApiTransport transport, List<Uri> candidates, {required Duration timeout}) async {
  Future<(SeerrFacts?, Refusal)> look(Uri url) async {
    try {
      final facts = await SeerrClient(transport: transport, baseUrl: url).getFacts().timeout(timeout);
      return (facts, Refusal.unreachable);
    } on SeerrRefused catch (error) {
      return (null, error.reason);
    } on CertificateNotTrusted catch (error) {
      return (null, error.isClockUnset ? Refusal.clockUnset : Refusal.notTrusted);
    } on Exception {
      return (null, Refusal.unreachable);
    }
  }

  var refusal = Refusal.unreachable;
  for (final attempt in [for (final url in candidates) look(url)]) {
    final (facts, reason) = await attempt;
    if (facts != null) {
      return facts;
    }

    refusal = reason.index > refusal.index ? reason : refusal;
  }
  throw SeerrRefused(refusal);
}

/// Ends the session of [account] there, and does not wait for it. It is up to the caller to forget it here.
void endSeerrSession(
  Account account, {
  required ApiTransport transport,
  required RequestsStore store,
  required Logger logger,
}) {
  final url = store.addressOf(account.serverId);
  final cookie = url == null ? null : store.cookieOf(account.id, url: url);
  if (cookie == null) {
    return;
  }

  final service = SeerrClient(transport: transport, baseUrl: url!, cookie: cookie);
  unawaited(
    service.signOut().onError<Exception>((error, _) => logger.debug('Requests did not end the session: $error')),
  );
}

enum SeerrState {
  /// Not connected.
  off,

  /// Not for people with an age limit.
  ageLimited,

  /// Was connected, and only the person can sign in again.
  signedOut,

  /// Connected, also while the service is away.
  on;

  /// Whoever is in one of these has chosen it, and gets to see it.
  static const connected = {on, signedOut};
}

/// The service for requests, for one person.
class SeerrConnection {
  SeerrConnection({
    required ApiTransport transport,
    required RequestsStore store,
    required Account account,
    required JellyfinClient client,
    required OwnAccount own,
    required Profile profile,
    required bool Function() isKnown,
    required Logger logger,
  }) : _transport = transport,
       _store = store,
       _account = account,
       _client = client,
       _own = own,
       _profile = profile,
       _isKnown = isKnown,
       _logger = logger;

  final ApiTransport _transport;
  final RequestsStore _store;
  final Account _account;
  final JellyfinClient _client;
  final OwnAccount _own;
  final Profile _profile;

  /// Whether the person is still on this device. If not, nothing of theirs may come back to it.
  final bool Function() _isKnown;
  final Logger _logger;

  final state = Observable(SeerrState.off);
  SeerrClient? _service;
  SeerrClient? _pictures;
  SeerrFacts? _facts;
  SeerrPerson? _person;

  /// The one that works most often, as long as nobody knows.
  PictureWay _pictureWay = PictureWay.page;

  late final _limits = Once(_loadLimits);
  late var _arrival = Once(_arrive);
  late var _pictureSearch = Once(_findPictureWay);
  Future<bool>? _renewal;

  /// Goes up whenever they are signed out here, so that a sign-in from before does not bring them back.
  int _turn = 0;
  bool _hasEntered = false;
  bool _hasSearched = false;

  /// Null until the first answer.
  SeerrFacts? get facts => _facts;

  SeerrPerson? get person => _person;

  PictureWay get pictureWay => _pictureWay;

  /// Where it is, also when this person has not connected.
  Uri? get address => _store.addressOf(_account.serverId);

  /// Follows what the server says about this person. Asks nobody anything unless there is an address.
  void start() {
    if (address case final url?) {
      if (_store.cookieOf(_account.id, url: url) case final cookie?) {
        _service = _newService(url, cookie);
        state.value = SeerrState.on;
      }
    }
    _profile.user.listen((_) => _followLimits());
    _followLimits();
  }

  /// Looks on the hosts of the Jellyfin server. Null when it is not there.
  Future<SeerrFacts?> find() async {
    // The second one is what the server calls itself. Away from home that may be somebody else's machine.
    final hosts = {_client.baseUrl.host, ?await _findLocalHost()};
    try {
      return await findSeerr(_transport, [
        for (final host in hosts)
          for (final scheme in const ['http', 'https']) Uri(scheme: scheme, host: host, port: seerrPort),
      ], timeout: seerrLookTimeout);
    } on SeerrRefused catch (error) {
      _logger.debug('No service for requests beside the server: $error');
      return null;
    }
  }

  /// Asks at an address someone typed. Throws [SeerrRefused].
  Future<SeerrFacts> look(String input) async {
    final candidates = addressCandidates(input, port: seerrPort);
    if (candidates.isEmpty) {
      throw const SeerrRefused(Refusal.invalidAddress);
    }

    return findSeerr(_transport, candidates, timeout: connectAttemptTimeout);
  }

  /// Signs in there and remembers it. Without a [password] through Quick Connect. Throws [SeerrRefused].
  Future<void> connect(Uri url, {String? password}) async {
    await _limits.get();
    await _signIn(url, password: password, isAsked: true);
    _startOver();
  }

  /// Only for this person. Nobody signs them in again but themselves.
  Future<void> disconnect() async {
    _endSession(_account);
    _drop(SeerrState.off);
    await _store.forget(_account.id, isOff: true);
  }

  /// For all [people] of this server, and forgets the address.
  Future<void> disconnectAll(Iterable<Account> people) async {
    people.forEach(_endSession);
    _drop(SeerrState.off);
    await _store.forgetServer(_account.serverId, accounts: people);
  }

  /// For every call with pictures in its answer. By then it is known which way they come. See [runWithoutPictures].
  Future<T> run<T>(Future<T> Function(SeerrClient service) call) async {
    final prepared = prepare();
    final answer = await runWithoutPictures(call);
    await prepared;
    return answer;
  }

  /// Finds out which way pictures come. Whoever knows that there will be some can do it beforehand.
  Future<void> prepare() => _pictureSearch.get().onError<Exception>((_, _) {});

  /// Every call goes through here: it waits until the person and the age limit are known, and signs in once more when
  /// the session has ended. Throws [Refusal.notAllowed] while nobody is connected.
  Future<T> runWithoutPictures<T>(Future<T> Function(SeerrClient service) call) async {
    final service = await _ready();
    try {
      return await call(service);
    } on SeerrRefused catch (error) {
      if (error.reason != Refusal.unclear) {
        rethrow;
      }
    }

    // Another call may have signed in again since this one was sent.
    if (identical(service, _service) && !await _renew(service)) {
      throw const SeerrRefused(Refusal.notAllowed);
    }

    return call(_connected);
  }

  /// Asks again what this person may do.
  Future<void> refreshPerson() => runWithoutPictures((service) async => _person = await service.getMe());

  /// For [run] first, so that it is known which way they come. What is on screen keeps its pictures when someone is signed
  /// out. Null when nobody ever was signed in.
  Uri? pictureUri(String file, {required int width}) => _pictures?.pictureUri(file, width: width, way: _pictureWay);

  Future<SeerrClient> _ready() async {
    await _limits.get();
    _connected;
    await _arrival.get();
    return _connected;
  }

  SeerrClient get _connected => switch (_service) {
    final service? when state.value == SeerrState.on => service,
    _ => throw SeerrRefused(state.value == SeerrState.signedOut ? Refusal.signedOut : Refusal.notAllowed),
  };

  /// No title is shown before it is certain that there is no limit. Until then it is our own server that is away.
  Future<void> _loadLimits() async {
    await _profile.load();
    if (_profile.hasAgeLimit == null) {
      await _profile.reload();
    }
    if (_profile.hasAgeLimit == null) {
      throw const ServerUnreachable('Nobody knows whether there is an age limit');
    }
  }

  void _followLimits() {
    final hasLimit = _profile.hasAgeLimit;
    if (hasLimit == null) {
      return;
    }

    if (!hasLimit) {
      if (state.value == SeerrState.ageLimited) {
        state.value = SeerrState.off;
      }
      unawaited(_enter());
      return;
    }

    _hasEntered = false;
    if (_store.hasSession(_account.id)) {
      _endSession(_account);
      unawaited(_store.forget(_account.id));
    }
    _drop(SeerrState.ageLimited);
  }

  /// Others on the device are signed in without being asked, where that gives nobody anything.
  Future<void> _enter() async {
    final url = address;
    if (url == null) {
      return;
    }

    // Once this device was taken elsewhere, there may be a stranger where the server was last.
    await _client.route.confirm();
    if (_hasEntered || state.value != SeerrState.off || _store.isOff(_account.id)) {
      return;
    }

    final wasSignedIn = _store.hasSession(_account.id);
    if (isBeside(_client.baseUrl, url)) {
      _hasEntered = true;
      try {
        return await _signIn(url);
      } on Exception catch (error) {
        _logger.debug('Could not sign in for requests: $error');
      }
    }
    if (wasSignedIn && state.value == SeerrState.off) {
      state.value = SeerrState.signedOut;
    }
  }

  /// What has to be known before anything else is asked. Both questions go out together.
  Future<void> _arrive() async {
    final service = _connected;
    final me = service.getMe()..ignore();
    final facts = await _findFacts(service);
    if (facts.baseUrl != service.baseUrl) {
      await _follow(facts.baseUrl);
    } else {
      await _renew(service, asked: me);
    }
    _facts = facts;
  }

  /// Without an answer they come the usual way. Only a service that was away is asked again.
  Future<void> _findPictureWay() async {
    final service = await _ready();
    try {
      _pictureWay = await service.findPictureWay();
    } on Exception catch (error) {
      _logger.debug('Nobody knows which way pictures come: $error');
    }
  }

  void _startOver() {
    _arrival = Once(_arrive);
    _pictureSearch = Once(_findPictureWay);
  }

  /// It may have moved with the server. Anywhere else someone has to say so.
  Future<SeerrFacts> _findFacts(SeerrClient service) async {
    try {
      return await service.getFacts();
    } on Exception catch (error) {
      final isGone = error is SeerrUnreachable || (error is SeerrRefused && error.reason == Refusal.notSeerr);
      if (!isGone) {
        rethrow;
      }

      final found = _hasSearched ? null : await find();
      _hasSearched = true;
      if (found != null && isBeside(_client.baseUrl, found.baseUrl)) {
        return found;
      }

      throw const SeerrUnreachable('It is not where it was');
    }
  }

  Future<void> _follow(Uri url) async {
    if (isBeside(_client.baseUrl, url)) {
      return _signInAgain(url);
    }

    await _store.setAddress(_account.serverId, url);
    _drop(SeerrState.signedOut);
    throw const SeerrRefused(Refusal.signedOut);
  }

  /// It says the same about a session that has ended and about a right that is missing, so this asks who it takes them
  /// for, unless that was [asked] already. Returns whether there is a new session. All that wait for it share one.
  Future<bool> _renew(SeerrClient service, {Future<SeerrPerson>? asked}) =>
      _renewal ??= _checkSession(service, asked ?? service.getMe()).whenComplete(() => _renewal = null);

  Future<bool> _checkSession(SeerrClient service, Future<SeerrPerson> me) async {
    try {
      _person = await me;
      return false;
    } on SeerrRefused catch (error) {
      if (error.reason != Refusal.unclear) {
        rethrow;
      }
    }

    await _signInAgain(service.baseUrl);
    return true;
  }

  Future<void> _signInAgain(Uri url) async {
    try {
      await _signIn(url);
    } on SeerrRefused catch (error) {
      // That passes. Everything else needs the person.
      if (error.reason == Refusal.noJellyfin || state.value != SeerrState.on) {
        rethrow;
      }

      _logger.debug('Requests want them to sign in again: $error');
      _drop(SeerrState.signedOut);
      throw const SeerrRefused(Refusal.signedOut);
    }
  }

  /// Whether someone may be signed in at [url] now without being asked. Where they were signed in before, a certificate
  /// says that it is still the same one.
  bool _isSafe(Uri url) =>
      isBeside(_client.baseUrl, url) || (url.isScheme('https') && _store.cookieOf(_account.id, url: url) != null);

  /// Keeps nothing until it is certain whose account it is.
  Future<void> _signIn(Uri url, {String? password, bool isAsked = false}) async {
    // It makes an account for whoever signs in, which would stay there.
    if (_profile.hasAgeLimit ?? true) {
      throw const SeerrRefused(Refusal.notAllowed);
    }

    final turn = _turn;
    final guest = SeerrClient(transport: _transport, baseUrl: url);
    if (password != null) {
      await guest.signInByPassword(name: _profile.user.value?.name ?? _account.userName, password: password);
    } else if (!await _own.canApproveDevices()) {
      throw const SeerrRefused(Refusal.quickConnectOff);
    } else if (!isAsked && !_isSafe(url)) {
      // Only now that the server has answered is it certain where this device is.
      throw const SeerrRefused(Refusal.signedOut);
    } else {
      await guest.signInByCode((code) async => await _own.approveDevice(code) == CodeAnswer.approved);
    }

    final me = await guest.getMe();
    final isThem = _plain(me.serverUserId) == _plain(_account.userId);
    if (!isThem || turn != _turn || !_isKnown() || (_profile.hasAgeLimit ?? true)) {
      await guest.signOut().onError<Exception>((error, _) => _logger.debug('Requests did not sign out: $error'));
      throw SeerrRefused(isThem ? Refusal.notAllowed : Refusal.otherServer);
    }

    await Future.wait([
      _store.setAddress(_account.serverId, url),
      _store.setCookie(_account.id, guest.cookie!, url: url),
    ]);
    _person = me;
    _service = _newService(url, guest.cookie!);
    state.value = SeerrState.on;
  }

  /// Ids come with and without dashes.
  static String? _plain(String? id) => id?.replaceAll('-', '').toLowerCase();

  SeerrClient _newService(Uri url, String cookie) {
    late final SeerrClient service;
    return _pictures = service = SeerrClient(
      transport: _transport,
      baseUrl: url,
      cookie: cookie,
      onCookie: (next) {
        if (identical(service, _service) && _isKnown()) {
          unawaited(_store.setCookie(_account.id, next, url: url));
        }
      },
    );
  }

  void _endSession(Account account) => endSeerrSession(account, transport: _transport, store: _store, logger: _logger);

  void _drop(SeerrState next) {
    _turn++;
    _service = null;
    _person = null;
    _startOver();
    state.value = next;
  }

  /// What the server calls itself on its own network.
  Future<String?> _findLocalHost() async {
    try {
      final info = await _client.system.getPublicSystemInfo().timeout(seerrLookTimeout);
      final host = Uri.tryParse(info.localAddress ?? '')?.host;
      return host == null || host.isEmpty ? null : host;
    } on Exception {
      return null;
    }
  }
}
