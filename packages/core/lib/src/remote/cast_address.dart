import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';

/// Finds the address at which a Chromecast reaches the server. It need not be the one that does here: Chromecasts ask
/// Google for names, which knows none of those at home, and what this computer calls itself leads nowhere from there.
class CastAddress {
  /// [check] asks whether the server with an ID answers at an address.
  const CastAddress({
    required Ways ways,
    required Future<ServerUnreachable?> Function(Uri address, {required String id}) check,
  }) : _ways = ways,
       _check = check;

  static final _loopback = RegExp(r'^(127\.[\d.]+|0\.0\.0\.0|::1?|(.+\.)?localhost)$');
  static final _numbers = RegExp(r'^\d+(\.\d+){3}$|:');

  /// Leads to another computer in each network, so it says nothing to anyone else.
  static final _linkLocal = RegExp('^fe[89ab]');

  /// Addresses that are kept free for texts like this one. The way there is the one to all others, and some networks have
  /// it for long numbers only.
  static const _farAway = ['192.0.2.1', '2001:db8::1'];

  final Ways _ways;
  final Future<ServerUnreachable?> Function(Uri address, {required String id}) _check;

  /// For an app that has the server at [server], and a device that is at [device], in numbers. Null when nobody but this
  /// computer reaches the server.
  Future<Uri?> find(Uri server, {required String serverId, required String device}) async {
    final host = server.host;
    // A certificate is made out to a name.
    if (server.isScheme('https') && !_loopback.hasMatch(host)) {
      return server;
    }

    final own = _findOwn(device);
    final numbers = _numbers.hasMatch(host) ? [host] : await _ways.lookUp(host);
    final candidates = {
      for (final number in numbers) _isThisComputer(number) ? own : number,
    }.nonNulls.where((number) => !_linkLocal.hasMatch(number));
    // What leads out another way than to the device may be a tunnel, which the device does not have.
    final beside = candidates.where((number) => _ways.findOwn(towards: number) == own);
    final checks = [
      for (final number in {...beside, ...candidates}) _checkAt(server, number, serverId: serverId),
    ];
    for (final check in checks) {
      if (await check case final address?) {
        return address;
      }
    }

    final isOnlyHere = _loopback.hasMatch(host) || (numbers.isNotEmpty && numbers.every(_loopback.hasMatch));
    // What stands before the server may answer to nothing but the name.
    return isOnlyHere ? null : server;
  }

  /// Where the device is only known by an address that says nothing to others, the way out to the internet has to do.
  String? _findOwn(String device) => [
    device,
    ..._farAway,
  ].map((other) => _ways.findOwn(towards: other)).nonNulls.where((number) => !_linkLocal.hasMatch(number)).firstOrNull;

  /// Towards an address of its own a computer speaks from that same address.
  bool _isThisComputer(String number) => _loopback.hasMatch(number) || _ways.findOwn(towards: number) == number;

  Future<Uri?> _checkAt(Uri server, String number, {required String serverId}) async {
    final address = server.replace(host: number);
    return number == server.host || await _check(address, id: serverId) == null ? address : null;
  }
}
