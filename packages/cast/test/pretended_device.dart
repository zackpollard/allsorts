import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cast/cast.dart';

/// Made for these tests and used nowhere else. Nobody vouches for it, as for that of any Chromecast.
const _certificate = '''
-----BEGIN CERTIFICATE-----
MIIBXTCCAQSgAwIBAgIUJmqUVR4xGLeLFHq8683RXdAbQJkwCgYIKoZIzj0EAwIw
FDESMBAGA1UEAwwJcHJldGVuZGVkMCAXDTI2MTIyNDA5MzQzOVoYDzIxMjYxMTMw
MDkzNDM5WjAUMRIwEAYDVQQDDAlwcmV0ZW5kZWQwWTATBgcqhkjOPQIBBggqhkjO
PQMBBwNCAAQ5p8L4WzsNUW/Ej4nsVHLRxKasNaA/zIImAOYqhZ+NT6iYASoGHIN9
I/KxLRBlcvzGUKQfRG6GPbZ+kT4vtF4gozIwMDAdBgNVHQ4EFgQUNnm9g60hoqT+
waHF2LQqXKJQsdUwDwYDVR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNHADBEAiB5
PRca2wiasn7fcSvhEwrzzaHnS3ebfq9x32qvIBgyJgIgMDVTdjC57TRW38pUh+Z7
S+Xr+EW6XASkRKneBO6THOY=
-----END CERTIFICATE-----
''';
const _key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgd9sgMN0rZ6th04Dt
7Ke9HtwiVepfKDy0PU6muC4g7bihRANCAAQ5p8L4WzsNUW/Ej4nsVHLRxKasNaA/
zIImAOYqhZ+NT6iYASoGHIN9I/KxLRBlcvzGUKQfRG6GPbZ+kT4vtF4g
-----END PRIVATE KEY-----
''';

/// A page that a [PretendedDevice] can show. It hears those who greeted it, and answers through [say].
abstract class PretendedPage {
  PretendedPage(this.name);

  final String name;

  /// Says something to one sender, or to everyone who greeted the page.
  late final void Function(String namespace, Json words, {String? to}) say;

  void hear(String sender, String namespace, Json words);

  /// The device puts something else in its place.
  void end() {}
}

/// A Chromecast that is only there for this PC. Keeps to what is known of real ones: nobody is heard who did not greet
/// first, a line without signs of life is cut, everyone learns of every change, and a page is said to be on its way
/// before it is there.
class PretendedDevice {
  /// Without a network. Only [connect] leads to it, and its time is that of the test.
  PretendedDevice({Map<String, PretendedPage Function()> pages = const {}}) : this._(null, pages, _usualPatience);

  PretendedDevice._(this._server, this._pages, this._patience) {
    _server?.listen((socket) {
      unawaited(socket.done.then<void>((_) {}, onError: (_) {}));
      _Sender(this, socket, add: socket.add, hangUp: socket.destroy);
    }, onError: (_) {});
  }

  static const _usualPatience = Duration(seconds: 10);

  static Future<PretendedDevice> start({
    InternetAddress? address,
    int port = 0,
    Map<String, PretendedPage Function()> pages = const {},
    Duration patience = _usualPatience,
  }) async {
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(_certificate))
      ..usePrivateKeyBytes(utf8.encode(_key));
    final server = await SecureServerSocket.bind(address ?? InternetAddress.loopbackIPv4, port, context);
    return PretendedDevice._(server, pages, patience);
  }

  final SecureServerSocket? _server;
  final Map<String, PretendedPage Function()> _pages;
  final Duration _patience;
  final _senders = <_Sender>[];
  int _started = 0;

  /// Everything it was asked to do, without signs of life.
  final asked = <CastMessage>[];

  /// What it answers when it is asked for its proof. Nothing when this is null.
  Uint8List? proof;
  Duration proofTime = Duration.zero;

  /// Hears everything and does nothing.
  bool isStuck = false;

  /// Nobody gets a line any more.
  bool isAway = false;

  /// Whether it says no to these words.
  bool Function(Json words) refuses = (_) => false;

  /// How long it takes until a page is there, and until it is gone when somebody asks for that.
  Duration delay = Duration.zero;
  Duration endTime = Duration.zero;

  /// How long after such an end it refuses to begin with a page. A television did that each time within 0.2 seconds, and
  /// never after 0.25.
  Duration rest = const Duration(milliseconds: 200);
  bool _isResting = false;

  double level = 0.5;
  bool isMuted = false;

  /// Another level does not make it louder than silence, as on some speakers.
  bool staysMuted = false;

  /// From silence to its loudest. It knows no level between two of them.
  int steps = 100;
  ({String id, String session, PretendedPage page})? _running;

  int get port => _server!.port;

  /// How many speak with it right now.
  int get lines => _senders.length;

  PretendedPage? get page => _running?.page;

  Json get _status {
    final running = _running;
    return {
      'volume': {'level': level, 'muted': isMuted, 'controlType': 'attenuation'},
      'applications': [
        {
          'appId': running?.id ?? 'E8C28D3C',
          'displayName': running?.page.name ?? 'Backdrop',
          'sessionId': running?.session ?? 'idle',
          'transportId': running?.session ?? 'idle',
          'isIdleScreen': running == null,
        },
      ],
    };
  }

  /// A line of its own, that needs no network.
  CastLine connect() {
    if (isAway) {
      throw const CastUnreachable('Away');
    }

    return CastLine(_Pipe(this));
  }

  /// As when somebody presses a key for it on the remote.
  void turn(double level) {
    this.level = level;
    _tellEveryone();
  }

  /// As when somebody presses Home on the remote.
  void leavePage() {
    final running = _running;
    if (running == null) {
      return;
    }

    _running = null;
    running.page.end();
    for (final sender in _senders) {
      if (sender.greeted.remove(running.session)) {
        sender.say(connectionNamespace, {'type': 'CLOSE'}, from: running.session);
      }
    }
    _tellEveryone();
  }

  /// The network is gone for a moment. What plays goes on.
  void cutLines() {
    for (final sender in [..._senders]) {
      sender.hangUp();
    }
  }

  /// Sends the same to everyone, whatever it is.
  void bring(List<int> data) {
    for (final sender in _senders) {
      sender._add(data);
    }
  }

  Future<void> stop() async {
    page?.end();
    cutLines();
    await _server?.close();
  }

  void _rest() {
    if (rest > Duration.zero) {
      _isResting = true;
      Timer(rest, () => _isResting = false);
    }
  }

  void _launch(String id) {
    _running?.page.end();
    final session = 'session-${++_started}';
    final page = _pages[id]!();
    page.say = (namespace, words, {to}) {
      for (final sender in _senders) {
        if (sender.greeted.contains(session) && (to == null || to == sender.name)) {
          sender.say(namespace, words, from: session, to: to);
        }
      }
    };
    _running = (id: id, session: session, page: page);
  }

  void _tellEveryone() {
    for (final sender in _senders) {
      sender.say(deviceNamespace, {'type': 'RECEIVER_STATUS', 'requestId': 0, 'status': _status});
    }
  }
}

/// Both ends of a line without a network.
class _Pipe implements CastChannel {
  _Pipe(PretendedDevice device) {
    _Sender(device, _outgoing.stream, add: _bring, hangUp: _end);
  }

  final _incoming = StreamController<Uint8List>();
  final _outgoing = StreamController<Uint8List>();

  @override
  final certificate = Uint8List(0);

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  void add(Uint8List data) => _outgoing.isClosed ? null : _outgoing.add(data);

  @override
  void cut() => _end();

  void _bring(List<int> data) => _incoming.isClosed ? null : _incoming.add(Uint8List.fromList(data));

  void _end() {
    unawaited(_incoming.close());
    unawaited(_outgoing.close());
  }
}

class _Sender {
  _Sender(
    this._device,
    Stream<Uint8List> incoming, {
    required void Function(List<int> data) add,
    required void Function() hangUp,
  }) : _add = add,
       _hangUp = hangUp {
    _device._senders.add(this);
    incoming.timeout(_device._patience).listen(_read, onError: (_) => this.hangUp(), onDone: this.hangUp);
  }

  final PretendedDevice _device;
  final void Function(List<int> data) _add;
  final void Function() _hangUp;
  final _reader = MessageReader();

  /// The device and the page that it may speak with.
  final greeted = <String>{};
  String? name;

  void hangUp() {
    _device._senders.remove(this);
    _hangUp();
  }

  void say(String namespace, Json words, {String from = castDevice, String? to}) =>
      _add(CastMessage.words(source: from, target: to ?? '*', namespace: namespace, words: words).write());

  void _read(Uint8List data) => _reader.add(data).forEach(_hear);

  void _hear(CastMessage message) {
    name = message.source;
    final words = message.words ?? const {};
    if (message.namespace == heartbeatNamespace) {
      if (words['type'] == 'PING' && !_device.isStuck) {
        say(heartbeatNamespace, {'type': 'PONG'}, to: name);
      }
      return;
    }

    _device.asked.add(message);
    if (message.namespace == connectionNamespace) {
      words['type'] == 'CONNECT' ? greeted.add(message.target) : greeted.remove(message.target);
      return;
    }

    if (_device.isStuck || !greeted.contains(message.target)) {
      return;
    }

    switch (message.namespace) {
      case proofNamespace:
        if (_device.proof case final Uint8List proof) {
          void show() => _add(
            CastMessage.bytes(source: castDevice, target: name!, namespace: proofNamespace, bytes: proof).write(),
          );
          _device.proofTime > Duration.zero ? Timer(_device.proofTime, show) : show();
        }
      case deviceNamespace:
        _do(words);
      case final namespace:
        _device.page?.hear(name!, namespace, words);
    }
  }

  void _do(Json words) {
    void answer(Json answer) => say(deviceNamespace, {...answer, 'requestId': words['requestId']}, to: name);
    void refuse(String type, String reason) => answer({'type': type, 'reason': reason});
    void answerStatus(Json status) => answer({'type': 'RECEIVER_STATUS', 'status': status});

    if (_device.refuses(words)) {
      return refuse('INVALID_REQUEST', 'NOT_ALLOWED');
    }

    switch (words) {
      case {'type': 'GET_STATUS'}:
        answerStatus(_device._status);
      case {'type': 'LAUNCH', 'appId': final String id}:
        if (!_device._pages.containsKey(id)) {
          return refuse('LAUNCH_ERROR', 'NOT_FOUND');
        }
        if (_device._isResting) {
          return refuse('LAUNCH_ERROR', 'SYSTEM_ERROR');
        }
        answerStatus({..._device._status}..remove('applications'));
        Timer(_device.delay, () {
          _device
            .._launch(id)
            .._tellEveryone();
        });
      case {'type': 'STOP', 'sessionId': final String session}:
        if (session != _device._running?.session) {
          return refuse('INVALID_REQUEST', 'INVALID_SESSION_ID');
        }
        void end() {
          if (_device._running?.session == session) {
            _device
              ..leavePage()
              .._rest();
          }
          answerStatus(_device._status);
        }
        _device.endTime > Duration.zero ? Timer(_device.endTime, end) : end();
      case {'type': 'SET_VOLUME', 'volume': final Json volume}:
        if (volume['level'] case final num level) {
          // On a TV with Android 11 only silence is muted then, whatever was before.
          _device
            ..level = (level * _device.steps).round() / _device.steps
            ..isMuted = level == 0 || (_device.staysMuted && _device.isMuted);
        }
        if (volume['muted'] case final bool isMuted) {
          _device.isMuted = isMuted;
        }
        answerStatus(_device._status);
        _device._tellEveryone();
      default:
        refuse('INVALID_REQUEST', 'INVALID_COMMAND');
    }
  }
}
