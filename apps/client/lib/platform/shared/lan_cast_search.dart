import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';

import 'cast_notices.dart';
import 'mdns.dart';

/// An [address] of this computer, in one of the networks that it is in.
typedef OwnAddress = ({NetworkInterface network, InternetAddress address});

/// Asks in every network of this computer who is there for Google Cast, and once more every few seconds while somebody
/// listens. A computer is often in several: at home, in a VPN, and in those of Docker.
class LanCastSearch implements CastSearch {
  const LanCastSearch({
    Future<List<OwnAddress>> Function() findOwn = findOwnAddresses,
    int port = Mdns.port,
    List<Duration> pauses = _usualPauses,
  }) : _findOwn = findOwn,
       _port = port,
       _pauses = pauses;

  /// After each question, and the last one after all that follow. The first question gets lost most easily.
  static const _usualPauses = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4)];

  final Future<List<OwnAddress>> Function() _findOwn;
  final int _port;
  final List<Duration> _pauses;

  static Future<List<OwnAddress>> findOwnAddresses() async => _listAddresses(await NetworkInterface.list());

  /// The one that leads from this computer to itself, for development versions, which leave everybody at home alone.
  static Future<List<OwnAddress>> findLoopback() async => [
    for (final own in _listAddresses(await NetworkInterface.list(includeLoopback: true)))
      if (own.address.isLoopback) own,
  ];

  static List<OwnAddress> _listAddresses(List<NetworkInterface> networks) => [
    for (final network in networks)
      for (final address in network.addresses) (network: network, address: address),
  ];

  @override
  Stream<List<CastNeighbour>> search() {
    final controller = StreamController<List<CastNeighbour>>();
    controller.onListen = () => controller.onCancel = _Search(this, controller.add).end;
    return controller.stream;
  }
}

/// What a socket is for. There are two ways to ask:
/// - From a port of our own, for answers that go to nobody else. Over Wi-Fi they arrive more surely than what is said to
///   everybody. But they come from someone whom nobody has asked by name, and strict firewalls such as `ufw` hold them back.
/// - From the port where everybody listens, for answers to everybody, which firewalls know. This way devices also say when
///   they come and go. Only Linux can listen there to nothing but that. Elsewhere it would take answers away from others.
typedef _Way = ({int network, InternetAddress own, bool isShared});

class _Search {
  _Search(this._settings, this._tell) {
    unawaited(_ask());
  }

  static final _question = Mdns.ask(castService);
  static final _questionToMe = Mdns.ask(castService, toMe: true);

  final LanCastSearch _settings;
  final void Function(List<CastNeighbour>) _tell;
  final _notices = CastNotices();
  final _roll = CastRoll();
  final _sockets = <_Way, RawDatagramSocket>{};
  var _questions = 0;
  Timer? _next;
  bool _isOver = false;

  void end() {
    _isOver = true;
    _next?.cancel();
    for (final socket in _sockets.values) {
      socket.close();
    }
  }

  /// Looks each time for the networks as well. They come and go with a cable, a VPN, and with sleep.
  Future<void> _ask() async {
    final ways = await _findWays();
    if (_isOver) {
      return;
    }

    _leave([..._sockets.keys.where((way) => !ways.containsKey(way))]);
    await Future.wait([
      for (final MapEntry(key: way, value: network) in ways.entries)
        if (!_sockets.containsKey(way)) _enter(way, network),
    ]);
    if (_isOver) {
      return;
    }

    _notices.ask();
    for (final MapEntry(key: way, value: socket) in _sockets.entries) {
      socket.send(way.isShared ? _question : _questionToMe, Mdns.everybody[way.own.type]!, _settings._port);
    }
    _report();
    _next = Timer(_settings._pauses.elementAtOrNull(_questions++) ?? _settings._pauses.last, _ask);
  }

  Future<Map<_Way, NetworkInterface>> _findWays() async {
    try {
      return {
        for (final (:network, :address) in await _settings._findOwn())
          if (address.type == InternetAddressType.IPv6)
            // The system chooses which of ours fits the one that is asked.
            (network: network.index, own: InternetAddress.anyIPv6, isShared: false): network
          else ...{
            (network: network.index, own: address, isShared: false): network,
            if (Platform.isLinux) (network: network.index, own: address, isShared: true): network,
          },
      };
    } on SocketException {
      return const {};
    }
  }

  Future<void> _enter(_Way way, NetworkInterface network) async {
    final RawDatagramSocket socket;
    try {
      socket = await _open(way, network);
    } on Exception {
      // The network is gone already, or another program has the port for itself.
      return;
    }
    if (_isOver) {
      return socket.close();
    }

    _sockets[way] = socket;
    // An error ends a socket, for example when its network goes. The next question opens another one.
    void drop([Object? _]) {
      socket.close();
      if (_sockets[way] == socket) {
        _sockets.remove(way);
      }
    }

    socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          _hear(socket, way.network);
        }
      },
      onError: drop,
      onDone: drop,
    );
  }

  Future<RawDatagramSocket> _open(_Way way, NetworkInterface network) async {
    final everybody = Mdns.everybody[way.own.type]!;
    final socket = await RawDatagramSocket.bind(way.isShared ? everybody : way.own, way.isShared ? _settings._port : 0);
    try {
      socket.setRawOption(
        way.own.type == InternetAddressType.IPv4
            ? RawSocketOption(RawSocketOption.levelIPv4, RawSocketOption.IPv4MulticastInterface, way.own.rawAddress)
            : RawSocketOption.fromInt(RawSocketOption.levelIPv6, RawSocketOption.IPv6MulticastInterface, way.network),
      );
      if (way.isShared) {
        socket.joinMulticast(everybody, network);
      }
      return socket;
    } on Exception {
      socket.close();
      rethrow;
    }
  }

  /// Whoever was heard there may still be heard elsewhere.
  void _leave(List<_Way> ways) {
    if (ways.isNotEmpty) {
      _notices.doubt();
    }
    for (final way in ways) {
      _sockets.remove(way)?.close();
    }
  }

  void _hear(RawDatagramSocket socket, int network) {
    if (socket.receive() case final Datagram answer) {
      _notices.hear(Mdns.read(answer.data), from: answer.address, network: network);
      _report();
    }
  }

  void _report() {
    if (_roll.update(_notices.neighbours) case final List<CastNeighbour> there) {
      _tell(there);
    }
  }
}
