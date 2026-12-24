import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/platform/linux/linux_discovery.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

const _everybody = '255.255.255.255';

/// A network that exists only here, with a firewall such as `ufw` in front of this computer if so wished. That lets
/// answers in only from those who were asked by name.
class _Home {
  _Home({this.hasFirewall = false});

  final bool hasFirewall;
  bool hasNetwork = true;

  /// The IDs of the servers in it, by their address.
  final servers = <String, String>{};

  /// The number of the card that leads there.
  static const card = 3;

  /// Whether a VPN has the better way to all of these addresses, and to strangers.
  bool hasVpn = false;

  /// Everyone who was asked by name in the VPN.
  final strangers = <String>[];

  /// Who may not be asked, by a rule of the firewall.
  final forbidden = <String>{};

  /// How many questions by name get lost.
  int losses = 0;

  /// Everyone who was asked, one by one.
  final asked = <String>[];
  final sockets = <_Socket>[];

  Future<RawDatagramSocket> bind() async {
    final socket = _Socket(this);
    sockets.add(socket);
    return socket;
  }

  Iterable<_Socket> get openSockets => sockets.where((socket) => socket.isOpen);
}

class _Socket extends Stream<RawSocketEvent> implements RawDatagramSocket {
  _Socket(this._home);

  final _Home _home;
  final _events = StreamController<RawSocketEvent>();
  final _answers = <Datagram>[];
  int _card = 0;
  bool isOpen = true;

  @override
  void setRawOption(RawSocketOption option) {
    expectSync((option.level, option.option), (RawSocketOption.levelIPv4, 50));
    final card = ByteData.sublistView(option.value).getUint32(0);
    if (card != 0 && card != _Home.card) {
      throw const OSError('Cannot assign requested address');
    }

    _card = card;
  }

  @override
  int send(List<int> question, InternetAddress address, int port) {
    if (!isOpen || (utf8.decode(question), port) != ('who is JellyfinServer?', 7359)) {
      return 0;
    }

    if (!_home.hasNetwork || _home.forbidden.contains(address.address)) {
      scheduleMicrotask(_fail);
      return 0;
    }

    final isToAll = address.address == _everybody;
    if (_home.hasVpn && _card == 0) {
      if (!isToAll) {
        _home.strangers.add(address.address);
      }
      return question.length;
    }

    _home.asked.add(address.address);
    if (!isToAll && _home.losses-- > 0) {
      return question.length;
    }

    for (final MapEntry(key: own, value: id) in _home.servers.entries) {
      if (isToAll ? !_home.hasFirewall : own == address.address) {
        final answer = jsonEncode({'Address': 'http://$own:8096', 'Id': id, 'Name': id});
        _answers.add(Datagram(utf8.encode(answer), InternetAddress(own), port));
        _events.add(RawSocketEvent.read);
      }
    }
    return question.length;
  }

  /// As a real one does: a moment after it could not send something, and for good. What went out before is lost too.
  void _fail() {
    if (isOpen) {
      _answers.clear();
      _events.addError(const SocketException('Send failed'));
      close();
    }
  }

  @override
  Datagram? receive() => _answers.isEmpty ? null : _answers.removeAt(0);

  @override
  void close() {
    isOpen = false;
    unawaited(_events.close());
  }

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _events.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  const own = '192.168.1.7';

  /// As many as in most homes, the nearest first.
  final street = [
    own,
    for (var last = 1; last < 255; last++)
      if (last != 7) '192.168.1.$last',
  ];

  late List<String> neighbours;
  late int Function(String neighbour) cardTo;
  setUp(() {
    neighbours = street;
    cardTo = (_) => _Home.card;
  });

  /// Looks around in [home], and writes down when each server came.
  ({List<(String, int)> found, StreamSubscription<DiscoveredServer> search, bool Function() isOver}) look(
    WidgetTester tester,
    _Home home,
  ) {
    final found = <(String, int)>[];
    var isOver = false;
    DateTime now() => tester.binding.clock.now();
    final start = now();
    final sut = LinuxDiscovery(
      listNeighbours: () async => [
        if (home.hasNetwork)
          for (final neighbour in neighbours) (address: InternetAddress(neighbour), card: cardTo(neighbour)),
      ],
      bind: home.bind,
    );
    final search = sut.search().listen(
      (server) => found.add((server.id, now().difference(start).inMilliseconds)),
      onDone: () => isOver = true,
    );
    addTearDown(search.cancel);
    return (found: found, search: search, isOver: () => isOver);
  }

  /// Goes on for as long as a [time], in small steps so that everything happens when it would.
  Future<void> wait(WidgetTester tester, Duration time) async {
    const step = Duration(milliseconds: 50);
    for (var passed = Duration.zero; passed < time; passed += step) {
      await tester.pump(step);
    }
  }

  testWidgets('finds a server behind a firewall that drops answers to a question to everybody', (tester) async {
    final home = _Home(hasFirewall: true)..servers['192.168.1.20'] = 'home';

    final (:found, search: _, :isOver) = look(tester, home);
    await wait(tester, const Duration(seconds: 7));

    expect(found.map((server) => server.$1), ['home']);
    expect(isOver(), isTrue);
    expect(home.openSockets, isEmpty);
  });

  testWidgets('gets round everybody behind a firewall in less than two seconds', (tester) async {
    final home = _Home(hasFirewall: true)..servers.addAll({own: 'here', street.last: 'last'});

    final (:found, search: _, isOver: _) = look(tester, home);
    await wait(tester, const Duration(seconds: 2));

    expect(found, [('here', 0), ('last', 1250)]);
  });

  testWidgets('asks a second time behind a firewall, because questions get lost', (tester) async {
    final home = _Home(hasFirewall: true)
      ..servers[own] = 'home'
      ..losses = 1;

    final (:found, search: _, isOver: _) = look(tester, home);
    await wait(tester, const Duration(seconds: 2));

    expect(found, [('home', 1250)]);
  });

  testWidgets('asks no strangers in a VPN that claims the same addresses', (tester) async {
    final home = _Home(hasFirewall: true)
      ..servers['192.168.1.20'] = 'home'
      ..hasVpn = true;

    final (:found, search: _, isOver: _) = look(tester, home);
    await wait(tester, const Duration(seconds: 7));

    expect(home.strangers, isEmpty);
    expect(found, [('home', 0)]);
  });

  testWidgets('finds a server when the way to somebody else has just gone', (tester) async {
    final home = _Home(hasFirewall: true)..servers['192.168.1.20'] = 'home';
    cardTo = (neighbour) => neighbour == '192.168.1.9' ? 4 : _Home.card;

    final (:found, search: _, isOver: _) = look(tester, home);
    await wait(tester, const Duration(seconds: 7));

    expect(found, [('home', 0)]);
    expect(home.asked, isNot(contains('192.168.1.9')));
  });

  for (final (who, forbidden) in [
    ('one neighbour', ['192.168.1.9']),
    ('everyone else', street.where((address) => address != '192.168.1.20')),
  ]) {
    testWidgets('finds a server behind a firewall that forbids to ask $who', (tester) async {
      final home = _Home(hasFirewall: true)
        ..servers['192.168.1.20'] = 'home'
        ..forbidden.addAll(forbidden);

      final (:found, search: _, isOver: _) = look(tester, home);
      await wait(tester, const Duration(seconds: 7));

      expect(found, [('home', 0)]);
      expect(home.openSockets, isEmpty);
    });
  }

  testWidgets('finds a server at once where nothing is in the way, and names it once', (tester) async {
    final home = _Home()..servers[street.last] = 'home';

    final (:found, search: _, isOver: _) = look(tester, home);
    await wait(tester, const Duration(seconds: 7));

    expect(found, [('home', 0)]);
    expect(home.asked, unorderedEquals([_everybody, _everybody, _everybody, ...street, ...street]));
  });

  testWidgets('takes no longer than elsewhere to say that there is nobody', (tester) async {
    final (found: _, search: _, :isOver) = look(tester, _Home());

    await wait(tester, const Duration(milliseconds: 5900));
    expect(isOver(), isFalse);

    await wait(tester, const Duration(milliseconds: 100));
    expect(isOver(), isTrue);
  });

  testWidgets('asks everyone in a large network at least once', (tester) async {
    neighbours = [for (var i = 0; i < 1024; i++) '10.0.${i ~/ 256}.${i % 256}'];
    final home = _Home(hasFirewall: true)..servers[neighbours.last] = 'home';

    final (:found, search: _, isOver: _) = look(tester, home);
    await wait(tester, const Duration(seconds: 7));

    expect(found, [('home', 5250)]);
    expect(home.asked, containsAll([_everybody, ...neighbours]));
  });

  testWidgets('goes on by itself once there is a network', (tester) async {
    final home = _Home(hasFirewall: true)
      ..servers[own] = 'home'
      ..hasNetwork = false;

    final (:found, search: _, isOver: _) = look(tester, home);
    await wait(tester, const Duration(seconds: 1));
    home.hasNetwork = true;
    await wait(tester, const Duration(seconds: 3));

    expect(found, [('home', 2000)]);
  });

  testWidgets('still asks everybody where it does not know who its neighbours are', (tester) async {
    neighbours = const [];
    final home = _Home()..servers['192.168.1.20'] = 'home';

    final (:found, search: _, isOver: _) = look(tester, home);
    await wait(tester, const Duration(seconds: 7));

    expect(found, [('home', 0)]);
    expect(home.asked, [_everybody, _everybody, _everybody]);
  });

  for (final after in [0, 600]) {
    testWidgets('asks nobody any more when nobody has listened since $after ms', (tester) async {
      final home = _Home();
      final (found: _, :search, isOver: _) = look(tester, home);
      await wait(tester, Duration(milliseconds: after));

      unawaited(search.cancel());
      final asked = home.asked.length;
      await wait(tester, const Duration(seconds: 7));

      expect(home.asked, hasLength(asked));
      expect(home.openSockets, isEmpty);
    });
  }
}
