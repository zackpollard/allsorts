import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';

import '../shared/lan_discovery.dart';
import 'neighbours.dart';

/// Asks everybody at home at once, as elsewhere, and each neighbour by itself as well. Firewalls such as `ufw` drop what
/// somebody answers whom nobody asked by name.
class LinuxDiscovery implements ServerDiscovery {
  const LinuxDiscovery({
    Future<List<Neighbour>> Function() listNeighbours = findNeighbours,
    Future<RawDatagramSocket> Function() bind = LanDiscovery.bind,
  }) : _listNeighbours = listNeighbours,
       _bind = bind;

  static final _everybody = (address: InternetAddress('255.255.255.255'), card: 0);
  static const _rounds = 3;
  static const _stepsInRound = 8;
  static const _pause = Duration(milliseconds: 250);

  /// How many are asked by themselves in one step. Each stays in a list of the kernel for 3 seconds when nobody is there,
  /// and that has 1024 places for everything this computer does.
  static const _atOnce = 48;

  final Future<List<Neighbour>> Function() _listNeighbours;
  final Future<RawDatagramSocket> Function() _bind;

  @override
  Stream<DiscoveredServer> search() {
    final controller = StreamController<DiscoveredServer>();
    controller.onListen = () => controller.onCancel = _Search(this, controller).end;
    return controller.stream;
  }
}

class _Search {
  _Search(this._settings, this._found) {
    unawaited(_goOn());
  }

  final LinuxDiscovery _settings;
  final StreamController<DiscoveredServer> _found;
  final _seen = <String>{};
  final _sockets = <RawDatagramSocket>[];

  /// Every neighbour twice, because questions get lost. In a large network the time is only enough for once.
  var _toAsk = const <Neighbour>[];
  var _asked = 0;
  var _step = 0;
  Timer? _next;
  bool _isOver = false;

  void end() {
    _isOver = true;
    _next?.cancel();
    for (final socket in _sockets) {
      socket.close();
    }
  }

  Future<void> _goOn() async {
    if (_step == LinuxDiscovery._rounds * LinuxDiscovery._stepsInRound) {
      end();
      return _found.close();
    }

    if (_step % LinuxDiscovery._stepsInRound == 0) {
      unawaited(_ask([LinuxDiscovery._everybody]));
      final neighbours = await _settings._listNeighbours();
      if (_isOver) {
        return;
      }

      _toAsk = [...neighbours, ...neighbours];
    }

    final next = [..._toAsk.skip(_asked).take(LinuxDiscovery._atOnce)];
    unawaited(_ask(next));
    _asked += next.length;
    _step++;
    _next = Timer(LinuxDiscovery._pause, _goOn);
  }

  /// With a socket that listens until the search is over, as late answers count too.
  Future<void> _ask(List<Neighbour> neighbours) async {
    if (neighbours.isEmpty) {
      return;
    }

    final RawDatagramSocket socket;
    try {
      socket = await _settings._bind();
    } on SocketException {
      return;
    }
    if (_isOver) {
      return socket.close();
    }

    _sockets.add(socket);
    socket.listen((event) => _hear(event == RawSocketEvent.read ? socket.receive() : null), onError: (_) {});
    socket.broadcastEnabled = true;
    final asked = [
      for (final neighbour in neighbours)
        if (_send(socket, neighbour)) neighbour,
    ];
    // One who cannot be asked, by a rule of the firewall for example, ends the socket a moment later, and with it the
    // answers of all others.
    if (asked.length < neighbours.length) {
      await _ask(asked);
    }
  }

  /// Whether the question went out. It only leaves through the card of this [neighbour], because a VPN may claim the same
  /// addresses, for strangers.
  static bool _send(RawDatagramSocket socket, Neighbour neighbour) {
    try {
      socket.setRawOption(throughCard(neighbour.card));
    } on OSError {
      // The card has gone just now.
      return false;
    }

    return socket.send(LanDiscovery.question, neighbour.address, LanDiscovery.port) > 0;
  }

  void _hear(Datagram? answer) {
    final server = answer == null ? null : LanDiscovery.parseAnswer(answer.data);
    if (server != null && !_isOver && _seen.add(server.id)) {
      _found.add(server);
    }
  }
}
