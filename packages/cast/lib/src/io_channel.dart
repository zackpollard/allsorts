import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'cast_exception.dart';
import 'cast_line.dart';
import 'constants.dart';

/// Opens the line to the device at [address]. Throws a [CastUnreachable] when there is none.
///
/// Every device makes its own certificate, so nobody can vouch for it here. Whether it is a real Chromecast only its
/// proof can say.
Future<CastLine> openCastLine(InternetAddress address, {int port = castPort, Duration limit = openLimit}) async =>
    CastLine(await _open(address, port, limit));

/// The same without a line on it, for a trial that wants to see what goes over it.
Future<CastChannel> openCastChannel(InternetAddress address, {int port = castPort, Duration limit = openLimit}) =>
    _open(address, port, limit);

Future<_SecureChannel> _open(InternetAddress address, int port, Duration limit) async {
  final watch = Stopwatch()..start();
  RawSocket? plain;
  try {
    plain = await RawSocket.connect(address, port, timeout: limit);
    final secure = RawSecureSocket.secure(plain, onBadCertificate: (_) => true);
    return _SecureChannel(await secure.timeout(limit - watch.elapsed));
  } on TimeoutException {
    // A secure socket cannot be closed before it is one. It would stay open for as long as the device likes.
    unawaited(plain?.close());
    throw const CastUnreachable('No answer in time');
  } on IOException catch (error) {
    throw CastUnreachable('$error');
  }
}

class _SecureChannel implements CastChannel {
  _SecureChannel(this._socket) : certificate = _socket.peerCertificate!.der {
    // A press of a button is one small message, and must not wait for the next one.
    _socket.setOption(SocketOption.tcpNoDelay, true);
    // What breaks while it writes comes out here too, and nowhere else.
    _socket.listen(_hear, onError: (_) => _incoming.close(), onDone: _incoming.close);
  }

  final RawSecureSocket _socket;
  final _incoming = StreamController<Uint8List>();

  /// What the socket has not taken yet.
  final _outgoing = Queue<Uint8List>();

  @override
  final Uint8List certificate;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  void add(Uint8List data) {
    if (!_incoming.isClosed) {
      _outgoing.add(data);
      _write();
    }
  }

  @override
  void cut() => unawaited(_socket.close());

  void _hear(RawSocketEvent event) {
    switch (event) {
      case RawSocketEvent.read:
        if (_socket.read() case final Uint8List data) {
          _incoming.add(data);
        }
      case RawSocketEvent.write:
        _write();
      case RawSocketEvent.readClosed:
        _incoming.close();
    }
  }

  /// It takes a part of what is long, and says when it takes more.
  void _write() {
    while (_outgoing.isNotEmpty) {
      final data = _outgoing.removeFirst();
      final written = _socket.write(data);
      if (written < data.length) {
        _outgoing.addFirst(Uint8List.sublistView(data, written));
        _socket.writeEventsEnabled = true;
        return;
      }
    }
  }
}
