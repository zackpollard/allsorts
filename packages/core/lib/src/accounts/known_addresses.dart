import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import 'server_address.dart';

/// Finds out whether a server answers at an address. Returns why not, or null when it does.
typedef AddressCheck = Future<ServerUnreachable?> Function(Uri address);

/// The addresses that lead to one server, such as one at home and one from outside. Finds out which of them does where
/// this device is now.
///
/// There is one for each host, so a secure address is never left for one that is not without someone's word.
class KnownAddresses implements ServerRoute {
  /// The first of [addresses] is the one that did last. When there are several, no question goes to any of them before
  /// [check] has found the server there.
  KnownAddresses(Iterable<Uri> addresses, {required AddressCheck check})
    : all = Observable(_onePerHost(addresses)),
      _check = check;

  static const _silence = ServerUnreachable('Not at any of its addresses', wasHeard: false);
  static const _moved = ServerUnreachable('At another address by now');

  /// The one in use comes first.
  final Observable<List<Uri>> all;
  final AddressCheck _check;

  /// Those under way. An address is not asked twice at once, because one that says nothing takes long to be sure of.
  final _checks = <Uri, Future<bool>>{};

  /// Why the server did not answer at an address the last time.
  final _failures = <Uri, ServerUnreachable>{};

  /// Whether the server has answered at [address] since this device may have been taken elsewhere, and not failed since.
  bool _isSure = false;

  @override
  Uri get address => all.value.first;

  bool get _hasChoice => all.value.length > 1;

  /// What someone can do something about says more than that nothing answers.
  ServerUnreachable get _failure => [
    for (final address in all.value) ?_failures[address],
  ].firstWhere((failure) => failure is CertificateNotTrusted, orElse: () => _silence);

  /// The one that [address] would take the place of.
  Uri? onHostOf(Uri address) => all.value.where((known) => known.host == address.host).firstOrNull;

  /// One more way there. The next question finds out which is best.
  void add(Uri address) {
    if (all.value.contains(address)) {
      return;
    }

    _isSure = false;
    final replaced = onHostOf(address);
    all.value = List.unmodifiable([
      for (final known in all.value) known == replaced ? address : known,
      if (replaced == null) address,
    ]);
  }

  /// The server has just answered at [address], and no longer does at the others. One at home is of no use then, but
  /// one for outside may only be out of reach from here.
  void moveTo(Uri address) =>
      _use(address, beside: isHomeAddress(address) ? all.value.where((known) => !isHomeAddress(known)) : all.value);

  void _use(Uri address, {required Iterable<Uri> beside}) {
    _isSure = true;
    all.value = List.unmodifiable([address, ...beside.where((known) => known.host != address.host)]);
  }

  /// The last one stays.
  void remove(Uri address) {
    if (!_hasChoice) {
      return;
    }

    _isSure = _isSure && address != this.address;
    all.value = List.unmodifiable(all.value.where((known) => known != address));
  }

  /// Where the server is now. Null when it does not answer anywhere. With only one address nobody asks.
  Future<Uri?> find() async {
    if (_hasChoice) {
      await _look();
    }
    return _hasChoice && !_isSure ? null : address;
  }

  /// This device may have been taken elsewhere, so the next question waits until it is known which address is best here.
  void lookAround() {
    if (_hasChoice) {
      _isSure = false;
      // What was asked elsewhere gets no answer here.
      _checks.clear();
      unawaited(_look());
    }
  }

  @override
  Future<void> confirm() async {
    if (_hasChoice) {
      await _look().timeout(otherAddressLimit, onTimeout: () {});
    }
  }

  @override
  Future<T> reach<T>(Future<T> Function() ask, {bool isRepeatable = true, bool isLasting = false}) async {
    if (!_hasChoice) {
      return ask();
    }

    if (!_isSure) {
      await _settle();
    }
    if (!_isSure) {
      throw _failure;
    }

    final asked = address;
    Future<void>? search;
    void look([_]) => search = _look();
    final doubt = isLasting ? Timer(addressDoubtDelay, look) : Timer.periodic(addressDoubtDelay, look);
    final left = Completer<T>()..future.ignore();
    final stop = all.listen((_) => address == asked || left.isCompleted ? null : left.completeError(_moved));
    try {
      return await (isRepeatable ? Future.any([ask(), left.future]) : ask());
    } on ServerUnreachable catch (error) {
      if (address == asked) {
        await (search ?? _look()).timeout(otherAddressLimit, onTimeout: () {});
      }
      if (address == asked || (error.wasHeard && !isRepeatable)) {
        rethrow;
      }
    } finally {
      stop();
      doubt.cancel();
    }
    return ask();
  }

  /// Has [ask] fetch what is at [uri], which may have been put together while the server was at another of its addresses.
  /// What is not on this server is fetched from where it is.
  Future<T> fetch<T>(Uri uri, Future<T> Function(Uri uri) ask) {
    final from = all.value.where((known) => _isBelow(uri, known)).firstOrNull;
    return from == null ? ask(uri) : reach(() => ask(_move(uri, from: from, to: address)));
  }

  static bool _isBelow(Uri uri, Uri address) =>
      (uri.scheme, uri.host, uri.port) == (address.scheme, address.host, address.port) &&
      uri.path.startsWith('${address.path}/');

  static Uri _move(Uri uri, {required Uri from, required Uri to}) => uri.replace(
    scheme: to.scheme,
    host: to.host,
    port: to.port,
    path: '${to.path}${uri.path.substring(from.path.length)}',
  );

  /// Waits until it is known where the server is. Not for long once it is no longer where it was last, because it may be
  /// gone altogether.
  Future<void> _settle() async {
    final search = _look();
    await Future.any([search, _isHere(address)]);
    if (!_isSure) {
      await search.timeout(otherAddressLimit, onTimeout: () {});
    }
  }

  /// Asks at all addresses at once, and uses the best of those where the server answers.
  Future<void> _look() async {
    final checks = {for (final address in all.value) address: _isHere(address)};
    final first = await _firstOf(checks);
    if (first == null) {
      return;
    }

    final better = {
      for (final MapEntry(key: address, value: check) in checks.entries)
        if (_rank(address) < _rank(first)) address: check,
    };
    final headStart = _isSure ? sureAddressHeadStart : betterAddressHeadStart;
    final best = await _firstOf(better).timeout(headStart, onTimeout: () => null) ?? first;
    // Someone may have taken it away meanwhile.
    if (!all.value.contains(best)) {
      return;
    }

    _isSure = true;
    if (best != address) {
      _use(best, beside: all.value);
    }
  }

  Future<bool> _isHere(Uri address) => _checks[address] ??= _ask(address);

  Future<bool> _ask(Uri address) async {
    final failure = await _check(address);
    unawaited(_checks.remove(address));
    if (failure == null) {
      _failures.remove(address);
      return true;
    }

    _failures[address] = failure;
    _isSure = _isSure && address != this.address;
    return false;
  }

  /// Nobody is taken to another address while the one in use still answers, not even home.
  int _rank(Uri address) => _isSure && address == this.address ? 0 : (isHomeAddress(address) ? 1 : 2);

  /// The first where the server answers, or null once it is clear that it does nowhere.
  static Future<Uri?> _firstOf(Map<Uri, Future<bool>> checks) {
    final found = Completer<Uri?>();
    final all = Future.wait([
      for (final MapEntry(key: address, value: check) in checks.entries)
        check.then((isHere) => isHere && !found.isCompleted ? found.complete(address) : null),
    ]);
    unawaited(all.then((_) => found.isCompleted ? null : found.complete(null)));
    return found.future;
  }

  static List<Uri> _onePerHost(Iterable<Uri> addresses) {
    final hosts = <String, Uri>{};
    for (final address in addresses) {
      hosts.update(address.host, (known) => known.scheme == 'https' ? known : address, ifAbsent: () => address);
    }
    return List.unmodifiable(hosts.values);
  }
}
