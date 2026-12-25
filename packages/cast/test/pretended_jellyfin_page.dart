import 'dart:async';

import 'package:cast/cast.dart';

import 'pretended_device.dart';

const _jellyfin = 'urn:x-cast:com.connectsdk';
const _ticks = 10 * 1000 * 1000;

/// Google's player, which is in every page that plays something.
abstract class PretendedPlayer extends PretendedPage {
  /// Films run [speed] times faster than their time, which is that of [now].
  PretendedPlayer(super.name, {this.speed = 1, this.now = DateTime.now});

  final int speed;
  final DateTime Function() now;

  /// Null without a film. Counts up with every new one.
  int session = 0;
  String state = 'IDLE';
  String? reason;
  bool isLoading = false;
  Json? media;
  double _place = 0;
  late DateTime _since = now();

  double get place =>
      _place +
      (state == 'PLAYING' ? now().difference(_since).inMilliseconds * speed / Duration.millisecondsPerSecond : 0);

  void set(String state, {double? place, String? reason}) {
    _place = place ?? this.place;
    _since = now();
    this.state = state;
    this.reason = reason;
    isLoading = false;
  }

  /// Everyone hears of it. Only now and then it says what the film is.
  void change(String state, {double? place, String? reason}) {
    set(state, place: place, reason: reason);
    say(mediaNamespace, describe(0));
  }

  Json describe(Object? number, {bool isWhole = false}) => {
    'type': 'MEDIA_STATUS',
    'requestId': number,
    'status': [
      if (session > 0 && (state != 'IDLE' || isLoading || !isWhole))
        {
          'mediaSessionId': session,
          'playbackRate': 1,
          'playerState': state,
          'currentTime': state == 'IDLE' ? 0 : place,
          'idleReason': ?reason,
          if (isLoading) 'extendedStatus': {'playerState': 'LOADING', 'media': media, 'mediaSessionId': session},
          if (isWhole || isLoading) 'media': media,
        },
    ],
  };

  @override
  void hear(String sender, String namespace, Json words) {
    if (namespace != mediaNamespace) {
      return;
    }

    hearPlayer(words);
    say(mediaNamespace, describe(words['requestId'], isWhole: true), to: sender);
  }

  void hearPlayer(Json words);
}

/// The page that Google has for everyone.
class PretendedGooglePage extends PretendedPlayer {
  PretendedGooglePage({super.speed}) : super('Google player');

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

/// What the server gives out for a title, with the tracks that it has chosen.
typedef PretendedStream = ({String address, String source, int? audio, int? subtitle});

/// A Jellyfin server as the page sees it. All of this may fail, and what the page does then is part of its faults.
abstract interface class PretendedJellyfin {
  Future<Json> getItem(String id);

  /// The server listens to the tracks only when the page also says of which version.
  Future<PretendedStream> open(
    String id, {
    required int from,
    required int? bitrate,
    String? source,
    int? audio,
    int? subtitle,
  });

  /// With `''` when a film begins, `/Progress` while it plays and `/Stopped` at its end.
  Future<void> report(String what, Json state);

  void close();
}

/// Who the page is to the server.
typedef PretendedJellyfinOpener =
    PretendedJellyfin Function({required Uri address, required String token, required String name});

/// Jellyfin's page, version 1.3.2, as far as somebody who speaks with it can tell. Says what it said on a real television
/// on 24 December 2026, in the same order and with the same pauses, faults included.
class PretendedJellyfinPage extends PretendedPlayer {
  /// It [wakes] so long after the device has it on, or never.
  PretendedJellyfinPage({
    required PretendedJellyfinOpener open,
    super.speed,
    super.now,
    Duration? wakes = const Duration(milliseconds: 15),
    this.deaf = 0,
    this.takes = _takesUsual,
    this.stopsAtOnce = false,
  }) : _open = open,
       super('Jellyfin') {
    if (wakes != null) {
      _after(wakes, () {
        _isAwake = true;
        _tell('volumechange');
        say(mediaNamespace, describe(0, isWhole: true));
      });
    }
  }

  static const _loadTime = Duration(milliseconds: 600);
  static const _pause = Duration(milliseconds: 50);
  static const _turn = Duration(milliseconds: 350);
  static const _beat = Duration(milliseconds: 250);

  /// The player gives up after this.
  static const _patience = Duration(seconds: 42);
  static const _reportTime = Duration(seconds: 10);

  final PretendedJellyfinOpener _open;

  /// It does not hear so many messages after its start.
  int deaf;

  /// Before that it hears nothing at all.
  bool _isAwake = false;

  /// How long the server takes until the first of a film comes, for the most that the page may get in bits per second.
  Duration Function(int? bitrate) takes;

  static Duration _takesUsual(int? _) => const Duration(milliseconds: 900);

  /// Films end right after they began.
  bool stopsAtOnce;

  /// How long a jump stands still where it goes to.
  Duration jumpTime = _pause;

  /// All that it was asked, in its own words.
  final asked = <Json>[];

  PretendedJellyfin? _server;

  /// Whoever spoke last. Nobody else hears anything of what it says in its own words.
  String? _sender;
  List<Json> _items = const [];
  int _index = 0;
  Json? _item;
  PretendedStream? _stream;
  double _length = 0;
  int? _bitrate;
  final _timers = <Timer>{};
  Timer? _pulse;
  DateTime? _reportedAt;
  bool _isOver = false;

  bool get isOn => state != 'IDLE' || isLoading;

  /// "Ready to cast" lies over the film, for as long as it plays.
  bool isCovered = false;

  /// Of the title that is on.
  String? get itemId => isOn ? _item!['Id'] as String? : null;
  PretendedStream? get stream => _stream;

  void _after(Duration time, void Function() work) => _timers.add(Timer(time ~/ speed, () => _isOver ? null : work()));

  Future<void> _wait(Duration time) {
    final done = Completer<void>();
    _after(time, done.complete);
    return done.future;
  }

  @override
  void end() {
    _isOver = true;
    _pulse?.cancel();
    for (final timer in _timers) {
      timer.cancel();
    }
    _server?.close();
  }

  /// As it does with the episodes after a single one.
  Future<void> addItself(Json item) async => _items = [..._items, item];

  /// As when somebody presses a key on the remote.
  Future<void> press(String command) => _do(command, const {});

  @override
  void hear(String sender, String namespace, Json words) {
    if (!_isAwake) {
      return;
    }

    super.hear(sender, namespace, words);
    if (namespace != _jellyfin || deaf-- > 0) {
      return;
    }

    asked.add(words);
    _sender = sender;
    if (words case {
      'command': final String command,
      'serverAddress': final String address,
      'accessToken': final String token,
      'receiverName': final String name,
    }) {
      _server?.close();
      _server = _open(address: Uri.parse(address), token: token, name: name);
      _bitrate = words['maxBitrate'] as int?;
      unawaited(_do(command, words['options'] as Json? ?? const {}));
    } else {
      _say({'type': 'error', 'message': 'Something is missing'});
    }
  }

  @override
  void hearPlayer(Json words) {
    if (words['type'] == 'STOP') {
      unawaited(_stop('CANCELLED'));
    }
  }

  Future<void> _do(String command, Json options) async {
    switch (command) {
      case 'PlayNow':
        final server = _server!;
        final List<Json> items;
        try {
          items = [
            for (final item in (options['items']! as List).cast<Json>()) await server.getItem(item['Id']! as String),
          ];
        } on Exception {
          // The real one forgets to look here, so nobody hears of it.
          return;
        }

        await _stop('CANCELLED');
        _items = items;
        _index = options['startIndex'] as int? ?? 0;
        await _start(options);
      case 'PlayNext' || 'PlayLast':
        _items = [
          ..._items,
          for (final item in (options['items']! as List).cast<Json>()) await _server!.getItem(item['Id']! as String),
        ];
      case 'NextTrack' when _index < _items.length - 1:
        await _go(_index + 1);
      case 'PreviousTrack' when _index > 0:
        await _go(_index - 1);
      case 'NextTrack' || 'PreviousTrack':
        break;
      case 'Seek' when isOn:
        final to = (options['position']! as num).toDouble();
        _tell('playbackprogress');
        change('BUFFERING', place: to);
        _after(jumpTime, () => state == 'BUFFERING' ? change('PLAYING') : null);
      case 'Pause' when isOn:
        change('PAUSED');
        _tell('playstatechange');
      case 'Unpause' when isOn:
        change('PLAYING');
        _tell('playstatechange');
      case 'Seek' || 'Pause' || 'Unpause':
        break;
      case 'Stop':
        await _stop('CANCELLED');
      case 'Identify' when state == 'PLAYING' || state == 'PAUSED':
        // These are the words for the end, and yet it plays on.
        _tell('playbackstop');
      case 'Identify':
        isCovered = isLoading;
      case 'SetAudioStreamIndex' || 'SetSubtitleStreamIndex':
        // The server says no to the broken numbers that it sends, and it goes on as before.
        break;
      default:
        _say({'type': 'playbackerror', 'message': 'NoCompatibleStream'});
    }
  }

  Future<void> _go(int index) async {
    await _stop('CANCELLED');
    _index = index;
    await _wait(_turn);
    await _start(const {});
  }

  Future<void> _start(Json options) async {
    final item = _items[_index];
    final from = options['startPositionTicks'] as int? ?? 0;
    final PretendedStream stream;
    try {
      stream = await _server!.open(
        item['Id']! as String,
        from: from,
        bitrate: _bitrate,
        source: options['mediaSourceId'] as String?,
        audio: options['audioStreamIndex'] as int?,
        subtitle: options['subtitleStreamIndex'] as int?,
      );
    } on Exception {
      _say({'type': 'connectionerror', 'message': ''});
      return _say({'type': 'playbackerror', 'message': 'NoCompatibleStream'});
    }

    await _wait(_loadTime);
    _item = item;
    _stream = stream;
    _length = (item['RunTimeTicks'] as int? ?? 0) / _ticks;
    final run = ++session;
    media = {
      'contentId': stream.address,
      'contentType': 'application/x-mpegURL',
      'duration': _length,
      'customData': {
        'itemId': item['Id'],
        'mediaSourceId': stream.source,
        'audioStreamIndex': stream.audio,
        'subtitleStreamIndex': stream.subtitle,
        'canClientSeek': true,
        'canSeek': true,
        'playMethod': 'Transcode',
        'runtimeTicks': item['RunTimeTicks'],
        'startPositionTicks': from,
      },
    };
    set('IDLE', place: 0);
    isLoading = true;
    isCovered = false;
    say(mediaNamespace, describe(1798147172869));
    _tell('playbackprogress');
    final time = takes(_bitrate);
    await _wait(time < _patience ? time : _patience);
    if (run != session || !isLoading) {
      return;
    }
    if (time >= _patience) {
      return _stop('ERROR');
    }

    change('BUFFERING', place: 0);
    change('BUFFERING', place: from / _ticks);
    await _wait(_pause);
    if (run != session || !isOn) {
      return;
    }

    change('PLAYING');
    _tell('playstatechange');
    _tell('playbackstart');
    _reportedAt = now();
    unawaited(_report(''));
    if (stopsAtOnce) {
      return _after(_pause, () => unawaited(_stop('CANCELLED')));
    }

    _pulse = Timer.periodic(_beat ~/ speed, (_) => unawaited(_pass()));
  }

  Future<void> _pass() async {
    if (state != 'PLAYING') {
      return;
    }

    if (_length > 0 && place >= _length) {
      return _finish();
    }

    _tell('playbackprogress');
    if (now().difference(_reportedAt!) * speed >= _reportTime) {
      _reportedAt = now();
      await _report('/Progress');
    }
  }

  Future<void> _finish() async {
    _pulse?.cancel();
    _tell('playstatechange');
    _tell('playbackprogress');
    final report = _report('/Stopped');
    set('IDLE');
    _tell('playbackstop');
    change('IDLE', reason: 'FINISHED');
    await report;
    if (_index < _items.length - 1) {
      _index++;
      await _wait(_turn);
      await _start(const {});
    }
  }

  Future<void> _stop(String reason) async {
    _pulse?.cancel();
    if (!isOn) {
      return;
    }

    final report = _report('/Stopped');
    final last = _state;
    change('IDLE', reason: reason);
    _say(_write('playbackstop', last));
    await report;
  }

  void _say(Json words) => _isOver ? null : say(_jellyfin, words, to: _sender);

  Json get _state => {
    'ItemId': itemId ?? '',
    'MediaSourceId': isOn ? _stream!.source : '',
    'PositionTicks': isOn ? (place * _ticks).round() : 0,
    'IsPaused': state == 'PAUSED',
    'PlayMethod': 'Transcode',
    'AudioStreamIndex': isOn ? _stream!.audio : null,
    'SubtitleStreamIndex': isOn ? _stream!.subtitle : null,
    'CanSeek': isOn,
  };

  void _tell(String type) => _say(_write(type, _state));

  Json _write(String type, Json state) => {
    'type': type,
    'data': {
      'ItemId': state['ItemId'],
      'PlayState': state,
      'NowPlayingItem': state['ItemId'] == '' ? {'Id': '', 'RunTimeTicks': 0} : _describeItem(),
    },
  };

  Json _describeItem() {
    final item = _item!;
    final sources = (item['MediaSources'] as List?)?.cast<Json>() ?? const [];
    return {
      for (final name in const ['Id', 'Name', 'Type', 'RunTimeTicks', 'SeriesName', 'IndexNumber']) name: ?item[name],
      'MediaStreams':
          sources.where((source) => source['Id'] == _stream!.source).firstOrNull?['MediaStreams'] ?? const [],
    };
  }

  Future<void> _report(String what) async {
    try {
      await _server!.report(what, _state);
    } on Exception {
      // The real one does not care either.
    }
  }
}
