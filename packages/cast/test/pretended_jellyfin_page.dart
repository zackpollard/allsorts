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

  /// Whether nothing moves although it says that it plays, which it does after every jump until the first of that comes.
  /// Only its rate tells.
  bool isStanding = false;

  /// The texts that it shows, by their numbers. Null while it has not said.
  List<int>? texts;

  /// Who asked something while a film loads. They get no answer before the first of that is there, which on a television
  /// took up to 9.3 seconds, and longer than anybody waited.
  final _waiting = <void Function()>[];

  double get place =>
      _place +
      (state == 'PLAYING' && !isStanding
          ? now().difference(_since).inMicroseconds * speed / Duration.microsecondsPerSecond
          : 0);

  void set(String state, {double? place, String? reason, bool isStanding = false}) {
    _place = place ?? this.place;
    _since = now();
    this.state = state;
    this.reason = reason;
    this.isStanding = isStanding;
    isLoading = false;
  }

  /// Everyone hears of it. Only now and then it says what the film is.
  void change(String state, {double? place, String? reason, bool isStanding = false}) {
    set(state, place: place, reason: reason, isStanding: isStanding);
    say(mediaNamespace, describe(0));
    for (final answer in [..._waiting]) {
      answer();
    }
    _waiting.clear();
  }

  Json describe(Object? number, {bool isWhole = false}) => {
    'type': 'MEDIA_STATUS',
    'requestId': number,
    'status': [
      if (session > 0 && (state != 'IDLE' || isLoading || !isWhole))
        {
          'mediaSessionId': session,
          'playbackRate': isStanding ? 0 : 1,
          'playerState': state,
          'currentTime': state == 'IDLE' ? 0 : place,
          'idleReason': ?reason,
          if (state != 'IDLE') 'activeTrackIds': ?texts,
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
    void answer() => say(mediaNamespace, describe(words['requestId'], isWhole: true), to: sender);
    isLoading ? _waiting.add(answer) : answer();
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

/// What the server gives out for a title, with the tracks that it has chosen. It calls the play itself by [run], and what
/// it converts for that as well.
typedef PretendedStream = ({String address, String source, String run, int? audio, int? subtitle});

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

  /// Completes when the first of it is there, [from] so many seconds on. That takes as long as the server needs.
  Future<void> load(PretendedStream stream, {required double from});

  /// With `''` when a film begins, `/Progress` while it plays and `/Stopped` at its end. Fails when the server says no.
  Future<void> report(String what, Json state);

  void close();
}

/// Who the page is to the server.
typedef PretendedJellyfinOpener =
    PretendedJellyfin Function({required Uri address, required String token, required String name});

/// Jellyfin's page, version 1.3.2, as far as somebody who speaks with it can tell. Says what it said on a real television
/// on 24 and 25 December 2026, in the same order and with the same pauses, faults included.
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

  /// What it is at the end of a title. The server takes none of that.
  static const _nothing = {'ItemId': '', 'MediaSourceId': '', 'PlaySessionId': '', 'IsPaused': false, 'CanSeek': false};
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

  /// How long a jump stands still where it goes to. That was 0.7 seconds, and 8 in a film that the server converts.
  Duration jumpTime = const Duration(milliseconds: 700);

  /// It writes the place of the next stops as a broken number, which happened in one of five.
  bool isBroken = false;

  /// All that it was asked, in its own words.
  final asked = <Json>[];

  PretendedJellyfin? _server;

  /// With what it got there.
  (String address, String token, String name)? _access;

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

  /// Completes when the player is done with what it loads. It neither stops that nor begins with anything else before.
  Future<void> _loading = Future.value();
  bool _isStopWanted = false;
  bool _isOver = false;

  /// Whether it tells after every word what it has on, which it never stops doing once it was asked to repeat.
  bool _isTelling = false;

  bool get isOn => state != 'IDLE' || isLoading;

  /// "Ready to cast" lies over the film, until the next one is loaded.
  bool isCovered = false;

  /// Of the title that is on.
  String? get itemId => isOn ? _item!['Id'] as String? : null;
  PretendedStream? get stream => _stream;

  bool get _hasNext => _index < _items.length - 1;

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
      final access = (address, token, name);
      if (access != _access) {
        // Not each time, as that would break off what is on its way from there.
        _server?.close();
        _server = _open(address: Uri.parse(address), token: token, name: name);
        _access = access;
      }
      _bitrate = words['maxBitrate'] as int?;
      unawaited(_do(command, words['options'] as Json? ?? const {}));
      _isTelling ? _tellAll() : null;
    } else {
      _say({'type': 'error', 'message': 'Something is missing'});
    }
  }

  @override
  void hearPlayer(Json words) {
    switch (words) {
      case {'type': 'STOP'}:
        _stop('CANCELLED');
      case {'type': 'EDIT_TRACKS_INFO', 'activeTrackIds': final List<Object?> chosen} when isOn && !isLoading:
        texts = chosen.cast();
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

        _items = items;
        _index = options['startIndex'] as int? ?? 0;
        _stop('CANCELLED');
        await _start(options);
      case 'PlayNext' || 'PlayLast':
        _items = [
          ..._items,
          for (final item in (options['items']! as List).cast<Json>()) await _server!.getItem(item['Id']! as String),
        ];
      case 'NextTrack' when _hasNext:
        await _go(_index + 1);
      case 'PreviousTrack' when _index > 0:
        await _go(_index - 1);
      case 'NextTrack' || 'PreviousTrack':
        break;
      // Whether the player hears any of these while it loads is not known.
      case 'Seek' when isOn && !isLoading:
        await _jump((options['position']! as num).toDouble());
      case 'Pause' when isOn && !isLoading:
        change('PAUSED');
        _tell('playstatechange');
      case 'Unpause' when isOn && !isLoading:
        change('PLAYING');
        _tell('playstatechange');
      case 'Seek' || 'Pause' || 'Unpause':
        break;
      case 'Stop':
        _stop('CANCELLED');
      case 'Identify' when state == 'PLAYING' || state == 'PAUSED':
        // These are the words for the end, and yet it plays on.
        _tell('playbackstop');
      case 'Identify':
        isCovered = isLoading;
      case 'SetRepeatMode':
        _isTelling = true;
      case 'SetAudioStreamIndex' || 'SetSubtitleStreamIndex':
        // The server says no to the broken numbers that it sends, and it goes on as before.
        break;
      default:
        _say({'type': 'playbackerror', 'message': 'NoCompatibleStream'});
    }
  }

  /// The server hears of it as often, also of a film that still loads.
  void _tellAll() {
    void tell(String type) {
      _tell(type);
      unawaited(_report('/Progress'));
    }

    tell('repeatmodechange');
    for (final time in const [Duration(milliseconds: 100), Duration(milliseconds: 500)]) {
      _after(time, () => tell('playbackprogress'));
    }
  }

  Future<void> _go(int index) async {
    _index = index;
    _stop('CANCELLED');
    await _wait(_turn);
    await _start(const {});
  }

  Future<void> _start(Json options) async {
    final server = _server!;
    final item = _items[_index];
    final from = options['startPositionTicks'] as int? ?? 0;
    final PretendedStream stream;
    try {
      stream = await server.open(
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
    final names = _findTexts();
    media = {
      'contentId': stream.address,
      'contentType': 'application/x-mpegURL',
      'duration': _length,
      'tracks': [
        for (final name in names) {'trackId': name, 'type': 'TEXT'},
      ],
      'customData': {
        'itemId': item['Id'],
        'mediaSourceId': stream.source,
        'audioStreamIndex': stream.audio,
        'subtitleStreamIndex': stream.subtitle,
        'canClientSeek': true,
        'canSeek': true,
        'playMethod': _method,
        'playSessionId': stream.run,
        'runtimeTicks': item['RunTimeTicks'],
        'startPositionTicks': from,
      },
    };
    set('IDLE', place: 0);
    isLoading = true;
    isCovered = _isStopWanted = false;
    say(mediaNamespace, describe(1798147172869));
    final time = takes(_bitrate);
    final last = _loading;
    final loading = Completer<void>();
    _loading = loading.future;
    await last;
    run > 1 ? _after(_pause, () => _tellLoading(run)) : null;
    final isThere = run == session && isLoading && await _fetch(stream, from: from / _ticks, time: time);
    loading.complete();
    if (_isOver) {
      return;
    }
    if (run != session) {
      // It takes the end of this one for that of the next.
      return _tellStop(_state);
    }
    if (!isThere) {
      return _halt('ERROR');
    }

    change('BUFFERING', place: 0);
    if (_isStopWanted) {
      return _halt('CANCELLED');
    }

    _showText(stream.subtitle, names);
    change('BUFFERING', place: from / _ticks);
    await _wait(_pause);
    if (run != session || !isOn) {
      return;
    }

    change('PLAYING');
    _tell('playstatechange');
    _tellStart();
    if (stopsAtOnce) {
      return _after(_pause, () => _stop('CANCELLED'));
    }

    _pulse = Timer.periodic(_beat ~/ speed, (_) => unawaited(_pass()));
  }

  /// The server hears of every film but the first before there is anything of it, and takes the zero for its place.
  void _tellLoading(int run) {
    if (run == session && isLoading) {
      _tell('playbackprogress');
      unawaited(_report('/Progress'));
    }
  }

  /// Returns whether anything came of that, for which it waits [time] at least.
  Future<bool> _fetch(PretendedStream stream, {required double from, required Duration time}) async {
    final waited = _wait(time < _patience ? time : _patience);
    try {
      await _server!.load(stream, from: from);
    } on Exception {
      return false;
    }
    await waited;
    return time < _patience;
  }

  void _tellStart() {
    _tell('playbackstart');
    _reportedAt = now();
    unawaited(_report(''));
  }

  List<int> _findTexts() => [
    for (final stream in _findStreams())
      if (stream['Type'] == 'Subtitle' && stream['IsTextSubtitleStream'] != false) stream['Index']! as int,
  ];

  /// Of a text that is not there it finds nothing, and leaves on what was.
  void _showText(int? wanted, List<int> names) => texts = switch (wanted) {
    null => [],
    final wanted when names.contains(wanted) => [wanted],
    _ => [...?texts?.where(names.contains)],
  };

  /// The player says at once that it plays there, and a moment later that it stands.
  Future<void> _jump(double to) async {
    final (run, stream) = (session, _stream!);
    _tell('playbackprogress');
    change(state, place: to);
    change(state, place: to, isStanding: state == 'PLAYING');
    final since = _since;
    final isThere = await _fetch(stream, from: to, time: jumpTime);
    if (_isOver || run != session || since != _since) {
      return;
    }
    if (!isThere) {
      return _halt('ERROR');
    }

    _tell('playbackprogress');
    change(state);
    _tell('playstatechange');
    _tellStart();
  }

  Future<void> _pass() async {
    if (state != 'PLAYING' || isStanding) {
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

  /// It has forgotten what was on when it tells the server of the end.
  Future<void> _finish() async {
    _pulse?.cancel();
    set('PLAYING', place: _length, isStanding: true);
    _tell('playstatechange');
    _tell('playbackprogress');
    unawaited(_report('/Progress'));
    final end = {..._nothing, 'PositionTicks': _count(_length)};
    _say(_write('playbackstop', end));
    unawaited(_report('/Stopped', end));
    change('IDLE', reason: 'FINISHED');
    if (_hasNext) {
      _index++;
      await _wait(_turn);
      await _start(const {});
    }
  }

  /// The player does not hear it while it loads, and ends that only when the first of it is there.
  void _stop(String reason) {
    _isStopWanted = isLoading;
    if (isOn && !isLoading) {
      unawaited(_halt(reason));
    }
  }

  Future<void> _halt(String reason) async {
    _pulse?.cancel();
    final place = _count(this.place);
    final last = {..._state, 'PositionTicks': isBroken ? place.floor() + 0.5 : place};
    change('IDLE', reason: reason);
    await _wait(_pause);
    await _tellStop(last);
  }

  /// When the server has answered, and with nothing left in the queue, the page shows that it is ready. It does not look
  /// whether something else is on by then.
  Future<void> _tellStop(Json state) async {
    _say(_write('playbackstop', state));
    if (await _report('/Stopped', state) && !_hasNext) {
      isCovered = isOn;
    }
  }

  /// A place in the numbers of the server. Not all seconds make a whole one of these.
  static num _count(double seconds) {
    final ticks = seconds * _ticks;
    return ticks == ticks.roundToDouble() ? ticks.round() : ticks;
  }

  void _say(Json words) => _isOver ? null : say(_jellyfin, words, to: _sender);

  Json get _state => {
    'ItemId': itemId ?? '',
    'MediaSourceId': isOn ? _stream!.source : '',
    'PlaySessionId': isOn ? _stream!.run : '',
    'PositionTicks': isOn ? (place * _ticks).round() : 0,
    'IsPaused': state == 'PAUSED',
    'PlayMethod': isOn ? _method : null,
    'AudioStreamIndex': isOn ? _stream!.audio : null,
    'SubtitleStreamIndex': isOn ? _stream!.subtitle : null,
    'CanSeek': isOn,
  };

  String get _method => _stream!.address.contains('.m3u8') ? 'Transcode' : 'DirectStream';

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
    return {
      for (final name in const ['Id', 'Name', 'Type', 'RunTimeTicks', 'SeriesName', 'IndexNumber']) name: ?item[name],
      'MediaStreams': _findStreams(),
    };
  }

  /// The tracks of the version that is on.
  List<Json> _findStreams() {
    final sources = (_item!['MediaSources'] as List?)?.cast<Json>() ?? const [];
    final source = sources.where((source) => source['Id'] == _stream!.source).firstOrNull;
    return (source?['MediaStreams'] as List?)?.cast() ?? const [];
  }

  /// Returns whether the server took it.
  Future<bool> _report(String what, [Json? state]) async {
    try {
      await _server!.report(what, state ?? _state);
      return true;
    } on Exception {
      // The real one does not care either.
      return false;
    }
  }
}
