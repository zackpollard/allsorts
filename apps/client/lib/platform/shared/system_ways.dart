import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:core/core.dart';

import 'c_library.dart';

/// Asks the system by a socket that nothing goes through, as Dart does not tell the own end of one.
class SystemWays implements Ways {
  const SystemWays();

  static const _datagrams = 2;

  /// The system wants one, whichever it is.
  static const _port = 9;

  static final _library = Platform.isWindows ? _startWindowsSockets() : cLibrary;
  static final _open = _library.lookupFunction<Int32 Function(Int32, Int32, Int32), int Function(int, int, int)>(
    'socket',
  );
  static final _connect = _library
      .lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>, Int32), int Function(int, Pointer<Uint8>, int)>('connect');
  static final _readOwn = _library
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Uint8>, Pointer<Int32>),
        int Function(int, Pointer<Uint8>, Pointer<Int32>)
      >('getsockname');
  static final _close = _library.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
    Platform.isWindows ? 'closesocket' : 'close',
  );

  /// Windows wants to be told before the first one.
  static DynamicLibrary _startWindowsSockets() {
    const version = 0x0202;
    const answerBytes = 408;
    final library = DynamicLibrary.open('ws2_32.dll');
    final start = library.lookupFunction<Int32 Function(Uint16, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>(
      'WSAStartup',
    );
    withBytes(answerBytes, (answer) => start(version, answer));
    return library;
  }

  @override
  Future<List<String>> lookUp(String name) async {
    try {
      return [for (final address in await InternetAddress.lookup(name)) address.address];
    } on SocketException {
      return const [];
    }
  }

  @override
  String? findOwn({required String towards}) {
    final other = InternetAddress.tryParse(towards);
    if (other == null) {
      return null;
    }

    final shape = _Shape.of(other.type);
    final socket = _open(shape.family, _datagrams, 0);
    if (socket < 0) {
      return null;
    }

    try {
      return withBytes(shape.length, (address) {
        final bytes = address.asTypedList(shape.length)..setAll(0, shape.write(other, port: _port));
        final isKnown =
            _connect(socket, address, shape.length) == 0 &&
            withBytes(sizeOf<Int32>(), (length) {
              length.cast<Int32>().value = shape.length;
              return _readOwn(socket, address, length.cast()) == 0;
            });
        return isKnown ? shape.read(bytes).address : null;
      });
    } finally {
      _close(socket);
    }
  }
}

/// How an address lies in memory. That is the same everywhere but for the number of its kind, and where that stands.
class _Shape {
  const _Shape._({required this.family, required this.length, required int start, required int size})
    : _start = start,
      _size = size;

  factory _Shape.of(InternetAddressType type) => type == InternetAddressType.IPv4
      ? const _Shape._(family: 2, length: 16, start: 4, size: 4)
      : _Shape._(family: _longFamily, length: 28, start: 8, size: 16);

  static final _longFamily = Platform.isWindows
      ? 23
      : _isApple
      ? 30
      : 10;
  static final _isApple = Platform.isMacOS || Platform.isIOS;

  final int family;
  final int length;
  final int _start;
  final int _size;

  Uint8List write(InternetAddress address, {required int port}) => Uint8List(length)
    ..setAll(0, _isApple ? [length, family] : [family, 0])
    ..setAll(2, [port >> 8, port & 0xff])
    ..setAll(_start, address.rawAddress);

  InternetAddress read(Uint8List bytes) =>
      InternetAddress.fromRawAddress(Uint8List.sublistView(bytes, _start, _start + _size));
}
