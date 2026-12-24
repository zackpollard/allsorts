import 'dart:async';
import 'dart:convert';

import 'package:cast/cast.dart';

import '../../../packages/cast/test/pretended_device.dart';
import '../../../packages/jellyfin_api/lib/io.dart';
import '../../../packages/jellyfin_api/lib/jellyfin_api.dart';

const _ticks = 10 * 1000 * 1000;

/// Google's player, which is in every page that plays something.
abstract class PretendedPlayer extends PretendedPage {
  PretendedPlayer(super.name, this.speed);

  /// Films run this much faster than their time.
  final int speed;

  String state = 'IDLE';
  double _place = 0;
  final _since = Stopwatch();
  Json? media;
  int session = 0;

  double get place => _place + (state == 'PLAYING' ? _since.elapsedMilliseconds * speed / 1000 : 0);

  void set(String state, {double? place}) {
    _place = place ?? this.place;
    _since
      ..reset()
      ..start();
    this.state = state;
  }

  void change(String state, {double? place}) {
    set(state, place: place);
    say(mediaNamespace, status(0));
  }

  Json status(Object? number) => {
    'type': 'MEDIA_STATUS',
    'requestId': number,
    'status': [
      if (session > 0) {'mediaSessionId': session, 'playerState': state, 'currentTime': place, 'media': ?media},
    ],
  };

  @override
  void hear(String sender, String namespace, Json words) {
    if (namespace == mediaNamespace) {
      hearPlayer(words);
      say(mediaNamespace, status(words['requestId']), to: sender);
    }
  }

  void hearPlayer(Json words) {}
}

/// The page that Google has for everyone.
class PretendedGooglePage extends PretendedPlayer {
  PretendedGooglePage({int speed = 1}) : super('Google player', speed);

  @override
  void hearPlayer(Json words) {
    switch (words) {
      case {'type': 'LOAD', 'media': final Json media}:
        session++;
        this.media = media;
        change('BUFFERING', place: 0);
        Timer(const Duration(milliseconds: 20), () => change('PLAYING'));
      // The answer is all that tells of these.
      case {'type': 'PAUSE'}:
        set('PAUSED');
      case {'type': 'SEEK', 'currentTime': final num place}:
        set('PLAYING', place: place.toDouble());
    }
  }
}

/// Jellyfin's page, as far as somebody who speaks with it can tell. It signs in on the server that it is told, and says
/// there what it plays.
class PretendedJellyfinPage extends PretendedPlayer {
  PretendedJellyfinPage({int speed = 1, this.deaf = 0, this.isBroken = false}) : super('Jellyfin', speed);

  /// It does not hear so many messages after its start.
  int deaf;

  /// Never plays anything.
  final bool isBroken;

  final _transport = IoTransport();
  JellyfinClient? _server;
  String? _sender;
  List<Json> _items = const [];
  int _index = 0;
  double _length = 0;
  Json _tracks = const {};
  Timer? _pulse;
  bool _isOver = false;

  String? get _item => state == 'IDLE' ? '' : _items.elementAtOrNull(_index)?['Id'] as String?;

  @override
  void hear(String sender, String namespace, Json words) {
    super.hear(sender, namespace, words);
    if (namespace != 'urn:x-cast:com.connectsdk' || deaf-- > 0) {
      return;
    }

    _sender = sender;
    final options = words['options'] as Json? ?? const {};
    final name = words['receiverName']! as String;
    _server = JellyfinClient(
      route: OneAddress(Uri.parse(words['serverAddress']! as String)),
      identity: ClientIdentity(
        client: 'Chromecast',
        version: '1.3.2',
        device: name,
        deviceId: base64.encode(utf8.encode(name)),
      ),
      transport: _transport,
      token: words['accessToken'] as String?,
    );
    unawaited(_do(words['command']! as String, options));
  }

  @override
  void end() {
    _isOver = true;
    _pulse?.cancel();
    _transport.close();
  }

  Future<void> _do(String command, Json options) async {
    switch (command) {
      case 'PlayNow':
        _items = (options['items']! as List).cast();
        _index = options['startIndex']! as int;
        _tracks = options;
        await _start((options['startPositionTicks']! as int) / _ticks);
      case 'NextTrack':
        await _stop();
        _index++;
        await _start(0);
      case 'Seek':
        change('PLAYING', place: (options['position']! as num).toDouble());
      case 'Pause':
        change('PAUSED');
        _tell('playstatechange');
      case 'Unpause':
        change('PLAYING');
        _tell('playstatechange');
      case 'Stop':
        await _stop();
      case 'Identify':
        _tell('playbackstop');
      default:
        // The real one takes it for a wish to play.
        _say({'type': 'playbackerror', 'message': 'NoCompatibleStream'});
    }
  }

  Future<void> _start(double from) async {
    _pulse?.cancel();
    final item = await _server!.library.getItem(itemId: _items[_index]['Id']! as String);
    if (isBroken || _isOver) {
      return;
    }

    session++;
    _length = (item.runTimeTicks ?? 0) / _ticks;
    media = {
      'contentId': '${_server!.resolveWithToken('/videos/${item.id}/stream')}',
      'contentType': 'video/mkv',
      'customData': {'itemId': item.id, 'canClientSeek': true, 'startPositionTicks': (from * _ticks).floor()},
    };
    change('BUFFERING', place: from);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (_isOver) {
      return;
    }

    change('PLAYING');
    _tell('playbackstart');
    await _report('/Sessions/Playing');
    _pulse?.cancel();
    _pulse = Timer.periodic(Duration(milliseconds: 1500 ~/ speed), (_) => unawaited(_beat()));
  }

  Future<void> _beat() async {
    if (_length > 0 && place >= _length) {
      await _stop();
      if (++_index < _items.length) {
        await _start(0);
      }
    } else if (state == 'PLAYING') {
      _tell('playbackprogress');
      await _report('/Sessions/Playing/Progress');
    }
  }

  Future<void> _stop() async {
    _pulse?.cancel();
    final report = _report('/Sessions/Playing/Stopped');
    change('IDLE');
    _tell('playbackstop');
    await report;
  }

  void _say(Json words) => say('urn:x-cast:com.connectsdk', words, to: _sender);

  Json get _state => {
    'ItemId': _item,
    'PositionTicks': (place * _ticks).round(),
    'IsPaused': state == 'PAUSED',
    'PlayMethod': 'DirectPlay',
    'AudioStreamIndex': _tracks['audioStreamIndex'] ?? 1,
    'SubtitleStreamIndex': _tracks['subtitleStreamIndex'] ?? -1,
    'CanSeek': true,
  };

  void _tell(String type) => _say({
    'type': type,
    'data': {'ItemId': _item, 'PlayState': _state},
  });

  Future<void> _report(String path) async {
    if (_isOver) {
      return;
    }

    try {
      await _server!.send('POST', path, body: _state);
    } on ApiException {
      // The real one does not care either.
    }
  }
}
