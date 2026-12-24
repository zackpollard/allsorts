import 'dart:async';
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

Future<_SecureChannel> _open(InternetAddress address, int port, Duration limit) async {
  final opening = SecureSocket.connect(address, port, onBadCertificate: (_) => true, timeout: limit);
  try {
    // The limit that a socket takes ends where the encryption begins.
    return _SecureChannel(await opening.timeout(limit));
  } on TimeoutException {
    // It may still open later, when nobody is waiting for it any more.
    unawaited(opening.then<void>((socket) => socket.destroy(), onError: (_) {}));
    throw const CastUnreachable('No answer in time');
  } on IOException catch (error) {
    throw CastUnreachable('$error');
  }
}

class _SecureChannel implements CastChannel {
  _SecureChannel(this._socket) : certificate = _socket.peerCertificate!.der {
    // A press of a button is one small message, and must not wait for the next one.
    _socket.setOption(SocketOption.tcpNoDelay, true);
    // What breaks while it writes comes out here, and nowhere else.
    unawaited(_socket.done.then<void>((_) {}, onError: (_) => _socket.destroy()));
  }

  final SecureSocket _socket;

  @override
  final Uint8List certificate;

  @override
  Stream<Uint8List> get incoming => _socket;

  @override
  void add(Uint8List data) => _socket.add(data);

  @override
  void cut() => _socket.destroy();
}
