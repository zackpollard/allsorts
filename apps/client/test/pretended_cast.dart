import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/platform/shared/cast_notices.dart';
import 'package:flutter_test/flutter_test.dart';

/// One record of multicast DNS. A [life] of zero takes it back. Of pointers there are several under one name. Everything else
/// replaces what was said before.
Uint8List writeRecord(String owner, int kind, List<int> data, {int life = 120}) =>
    (BytesBuilder()
          ..add(writeName(owner))
          ..add([
            0,
            kind,
            if (kind == 12) 0 else 0x80,
            1,
            ..._short(life >> 16),
            ..._short(life),
            ..._short(data.length),
          ])
          ..add(data))
        .takeBytes();

Uint8List writeName(String name) => Uint8List.fromList([
  for (final label in name.split('.')) ...[utf8.encode(label).length, ...utf8.encode(label)],
  0,
]);

Uint8List writeAnswer(List<Uint8List> records) => Uint8List.fromList([
  ...[0, 0, 0x84, 0, 0, 0],
  ..._short(records.length),
  ...[0, 0, 0, 0],
  for (final record in records) ...record,
]);

List<int> _short(int number) => [number >> 8 & 0xff, number & 0xff];

/// A Chromecast or a speaker, as it would describe itself.
class PretendedCast {
  PretendedCast(
    this.id, {
    String? name,
    this.model = 'Chromecast',
    this.port = 8009,
    this.abilities = 4101,
    List<String>? at,
  }) : name = name ?? id,
       addresses = at ?? ['127.0.77.1'];

  final String id;
  String name;
  final String model;
  int port;
  int abilities;
  List<String> addresses;

  /// How many questions it lets go by, for they get lost.
  int misses = 0;

  /// Whether an answer to whoever asked arrives, which a strict firewall does not let happen.
  bool reachesOne = true;

  /// Whether one to everybody does, which gets lost on some Wi-Fi.
  bool reachesAll = true;

  /// Who has asked, with what.
  final questions = <Datagram>[];
  final _sockets = <RawDatagramSocket>[];
  late int _port;

  static final everybody = InternetAddress('224.0.0.251');

  String get service => '$id.$castService';
  String get _host => '$id.local';

  Uint8List get pointer => _point();

  Uint8List get place => writeRecord(service, 33, [0, 0, 0, 0, ..._short(port), ...writeName(_host)]);

  Uint8List get texts => writeRecord(service, 16, [
    for (final text in ['id=$id', 'fn=$name', 'md=$model', 'ca=$abilities', 've=05']) ...[
      utf8.encode(text).length,
      ...utf8.encode(text),
    ],
  ]);

  List<Uint8List> get whereabouts => [
    for (final address in addresses.map(InternetAddress.new))
      writeRecord(_host, address.type == InternetAddressType.IPv4 ? 1 : 28, address.rawAddress),
  ];

  /// All of it in one go, as they do.
  Uint8List get notice => writeAnswer([pointer, texts, place, ...whereabouts]);

  Uint8List get goodbye => writeAnswer([_point(life: 0)]);

  Uint8List _point({int life = 120}) => writeRecord(castService, 12, writeName(service), life: life);

  /// Lives on this computer until the test is over. Its [home] is the address that its answers come from.
  Future<void> moveIn(int port, {String home = '127.0.77.1'}) async {
    _port = port;
    final loopback = (await NetworkInterface.list(
      includeLoopback: true,
    )).firstWhere((network) => network.addresses.any((address) => address.isLoopback));
    final ear = await RawDatagramSocket.bind(everybody, port);
    ear.joinMulticast(everybody, loopback);
    final mouth = await RawDatagramSocket.bind(home, 0);
    final way = RawSocketOption(
      RawSocketOption.levelIPv4,
      RawSocketOption.IPv4MulticastInterface,
      InternetAddress.loopbackIPv4.rawAddress,
    );
    mouth.setRawOption(way);
    _sockets.addAll([ear, mouth]);
    addTearDown(leave);
    ear.listen((event) {
      final question = event == RawSocketEvent.read ? ear.receive() : null;
      if (question == null || question.data[2] & 0x80 != 0) {
        return;
      }

      questions.add(question);
      if (questions.length <= misses) {
        return;
      }

      final isToOne = question.data[question.data.length - 2] & 0x80 != 0;
      if (isToOne && reachesOne) {
        mouth.send(notice, question.address, question.port);
      } else if (!isToOne && reachesAll) {
        say(notice);
      }
    });
  }

  /// To everybody.
  void say(Uint8List words) => _sockets.last.send(words, everybody, _port);

  /// Without a word.
  void leave() {
    for (final socket in _sockets) {
      socket.close();
    }
  }
}
