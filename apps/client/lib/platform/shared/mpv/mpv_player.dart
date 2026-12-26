import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import '../../../constants.dart';
import '../../../dev/timing.dart';
import '../../../picture_area.dart';
import '../player_calls.dart';
import 'mpv.dart';
import 'mpv_subtitles.dart';
import 'sound_output.dart';

/// Where mpv shows its picture. Each platform has its own.
abstract interface class MpvScreen {
  /// Lets [mpv] draw here. Has to be done before the first video. Throws [PlayerException].
  Future<void> attach(Mpv mpv);

  /// Hears of everything that is watched.
  void onChange(MpvChanged change);

  /// Takes away what is left of the last video.
  void clear();
}

/// libmpv as the player. There is one for as long as the app runs, and each video is a file it is told to play.
class MpvPlayer implements VideoPlayer {
  /// [findSoundOutputs] is for a [SoundOutput].
  MpvPlayer(
    this._mpv, {
    required MpvScreen screen,
    required Logger logger,
    Future<Set<String>> Function()? findSoundOutputs,
  }) : _screen = screen,
       _logger = logger,
       sound = SoundOutput(_mpv, find: findSoundOutputs) {
    _mpv.onEvent = _onEvent;
    MpvSession._watched.forEach(_mpv.watch);
  }

  /// What the player says of one video. A broken broadcast can bring several complaints a second.
  static const _mostWords = 30;

  final Mpv _mpv;
  final SoundOutput sound;
  final MpvScreen _screen;
  final Logger _logger;
  final _pictureSize = ValueNotifier<Size?>(null);
  final _shape = ValueNotifier(PictureShape.fit);
  Future<void>? _attaching;
  MpvSession? _session;

  /// The number of the file that everything is about now.
  int? _file;
  int _words = 0;

  /// Null while there is no picture.
  ValueListenable<Size?> get pictureSize => _pictureSize;

  ValueListenable<PictureShape> get shape => _shape;

  @override
  void setPictureShape(PictureShape shape) => _shape.value = shape;

  @override
  void rest() {}

  @override
  void expect(NextSong? next) {}

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    try {
      // Where there is nothing to draw on when a file is loaded, mpv plays its sound only.
      await (_attaching ??= _attach());
    } on PlayerException catch (error) {
      _attaching = null;
      // That is so for every video, whatever the server makes of it.
      throw PlayerMissing(error.reason);
    }

    mark(Moment.answered);
    _forgetPicture();
    return _session = MpvSession._(this, uri, aspectRatio: picture?.aspectRatio, isGrowing: isGrowing);
  }

  Future<void> _attach() async {
    await _screen.attach(_mpv);
    sound.watch();
  }

  void _forgetPicture() {
    _pictureSize.value = null;
    _screen.clear();
  }

  /// The one that took the place of [session] has already ended its file.
  void _close(MpvSession session) {
    if (session != _session) {
      return;
    }

    _session = null;
    _forgetPicture();
    unawaited(_describePlaying());
    _mpv.command(const ['stop']).ignore();
  }

  Future<void> _describePlaying() async {
    final [decoder, late, undecoded] = await [
      'hwdec-current',
      'frame-drop-count',
      'decoder-frame-drop-count',
    ].map(_mpv.get).wait;
    if (decoder != null) {
      _logger.debug('mpv decoded with $decoder, and left out $late pictures late and $undecoded undecoded');
    }
  }

  void _onEvent(MpvEvent event) {
    switch (event) {
      case MpvStarted(:final number):
        _file = number;
        _words = 0;
      case MpvSaid(:final part, :final text, :final isError):
        _session?._hear(text, isError: isError);
        if (++_words <= _mostWords) {
          _logger.debug(withoutSecrets('mpv, $part: $text'));
        }
      case MpvEnded(:final number):
        _tell(event, of: number);
        _file = null;
      case MpvChanged():
        sound.onChange(event);
        _screen.onChange(event);
        _tell(event, of: _file);
      case _:
        _tell(event, of: _file);
    }
  }

  void _tell(MpvEvent event, {required int? of}) {
    if (of != null && of == _session?._number) {
      _session!._onEvent(event);
    }
  }
}

class MpvSession implements PlayerSession {
  MpvSession._(this._player, this._uri, {required this.aspectRatio, required this.isGrowing}) {
    // Nobody may be waiting for it when it fails.
    _ready.future.ignore();
  }

  static final _watched = [
    'video-params',
    'vid',
    'seekable',
    'cache-speed',
    'demuxer-cache-time',
    'duration',
    ...MpvSubtitles.watched,
  ];

  /// What FFmpeg begins with when it is about the way to the server, and not about what is in the file.
  static final _aboutConnection = RegExp('(https?|tcp|tls|hls): ');

  /// How much less than its length a file can have and still be all there.
  static const _missingAtEnd = Duration(seconds: 2);

  /// Longer than anyone waits for a jump. Whoever asked for it knows better when to give up.
  static const _seekTimeout = Duration(seconds: 45);

  /// mpv says it anew every second, but not while it waits for the server. Then nothing comes in.
  static const _speedLifetime = Duration(seconds: 2);

  /// How long after its start a video that is still being made is told to go to where it already began.
  static const _beginning = Duration(seconds: 2);

  final MpvPlayer _player;
  final Uri _uri;

  /// See [VideoPlayer.open].
  final double? aspectRatio;

  /// See [VideoPlayer.open].
  final bool isGrowing;

  final _events = StreamController<PlayerEvent>.broadcast();
  final _calls = PlayerCalls();
  final _ready = Completer<void>();
  late final _subtitles = MpvSubtitles(_mpv, findTracks: () => _findTracks('sub'));

  /// Of the file. Null until mpv knows of it.
  int? _number;

  /// Where it begins. The first jump goes there, because other players cannot begin in the middle.
  Duration? _start;
  bool _hasPlayed = false;
  bool _isOver = false;
  Duration _position = Duration.zero;
  bool _canSeek = true;

  /// The jump that someone waits for.
  Completer<void>? _jump;

  /// Whether mpv has heard of it, and whether it has left for there. Before that, a picture belongs to the place before.
  bool _isJumpKnown = false;
  bool _isJumping = false;

  /// Whether mpv has left for another place and has nothing of it to show yet.
  bool _isOnItsWay = false;

  Map<String, Object?>? _picture;
  String? _lastWord;

  /// Whether anything was wrong with the connection, how far the file came in, and how long it is.
  bool _hadTrouble = false;
  Duration? _loaded;
  Duration? _length;

  /// Bytes a second, since when, and what came in before.
  double _speed = 0;
  final _speedAge = Stopwatch()..start();
  double _receivedBefore = 0;

  Mpv get _mpv => _player._mpv;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare({Duration? start}) async {
    _start = _position = start ?? Duration.zero;
    await _run(() => _load().timeout(isGrowing ? growingWaitLimit : defaultPrepareLimit));
    mark(Moment.opened);
  }

  Future<void> _load() async {
    _number = await _mpv.load(
      _uri,
      options: {
        'pause': 'yes',
        'speed': '1',
        'volume': '100',
        'aid': 'auto',
        ...MpvSubtitles.none,
        // To begin at the beginning, mpv would first read the end of the file, where most say what is where.
        if (_start! > Duration.zero) 'start': _toSeconds(_start!),
        // Of a list that still grows, FFmpeg would begin near the end.
        if (_uri.path.endsWith('.m3u8')) 'demuxer-lavf-o': 'live_start_index=0',
      },
    );
    await _ready.future;
    if (await _hasLostPicture()) {
      throw const PlayerException('The picture cannot be decoded', isRefusal: true);
    }
  }

  @override
  Future<void> play() async {
    _hasPlayed = true;
    if (_isOver) {
      return _add(const PlayerEnded());
    }

    await _run(() => _mpv.set('pause', 'no'));
    unawaited(markMoving(getPosition));
  }

  @override
  Future<void> pause() => _run(() => _mpv.set('pause', 'yes'));

  @override
  Future<void> seek(Duration position) async {
    final isThere = _start == position && (!_hasPlayed || (isGrowing && await getPosition() - position < _beginning));
    _start = null;
    if (isThere) {
      return;
    }

    if (!_canSeek) {
      throw const PlayerException('This video goes in one direction only');
    }

    final jump = Completer<void>();
    // Whoever waits for the jump before now waits for this one.
    _jump?.complete(jump.future);
    _jump = jump;
    _isJumpKnown = _isJumping = false;
    try {
      await _run(() => _mpv.command(['seek', _toSeconds(position), 'absolute+exact']));
      _isJumpKnown = jump == _jump || _isJumpKnown;
    } on PlayerException {
      _endJump();
      rethrow;
    }
    await _run(() => jump.future.timeout(_seekTimeout));
  }

  void _endJump([PlayerException? error]) {
    final jump = _jump;
    _jump = null;
    error == null ? jump?.complete() : jump?.completeError(error);
  }

  @override
  Future<List<InnerTrack>> listSubtitles() async {
    try {
      return await _run(_subtitles.list);
    } on PlayerException {
      return const [];
    }
  }

  @override
  Stream<List<InnerPiece>> readSubtitles(int place) => _subtitles.read(place);

  @override
  Future<bool> selectAudio(int? Function(int count) find) async {
    final tracks = await _run(() => _findTracks('audio'));
    final ordinal = find(tracks.length);
    if (ordinal == null) {
      return false;
    }

    final id = '${tracks[ordinal]['id']}';
    if (tracks[ordinal]['selected'] == true) {
      return true;
    }

    await _run(() => _mpv.set('aid', id));
    // One that cannot be decoded is turned off again.
    return await _run(() => _mpv.get('aid')) == id;
  }

  @override
  Future<bool> setSpeed(double speed) async {
    await _run(() => _mpv.set('speed', speed));
    return true;
  }

  @override
  Future<Duration> getPosition() async =>
      _position = _readDuration(await _run(() => _mpv.get('time-pos'))) ?? _position;

  /// mpv makes ordinary colours of HDR where it draws on something that has no more than those. It turns every kind of HDR
  /// into the one that screens have. Where the app shows its pictures, it only knows what it was told to make of them.
  @override
  Future<ShownRange?> getShownRange() async {
    final picture = _picture;
    // Until mpv has decoded a picture, it only says how large the file calls it.
    if (picture == null || picture['gamma'] == null) {
      return null;
    }

    final drawn = jsonDecode(await _ask('video-target-params') ?? '{}') as Map<String, Object?>;
    final isHdr = _isHdr(picture['gamma']);
    final isDrawnInHdr = _isHdr(drawn['gamma'] ?? await _ask('target-trc'));
    return (
      range: isHdr && isDrawnInHdr ? VideoRangeType.hdr10 : VideoRangeType.sdr,
      isConverted: isHdr && !isDrawnInHdr,
    );
  }

  static bool _isHdr(Object? gamma) => const {'pq', 'hlg'}.contains(gamma);

  @override
  Future<PictureWork?> getPictureWork() async {
    final [used, ...leftOut] = await ['hwdec-current', 'frame-drop-count', 'decoder-frame-drop-count'].map(_ask).wait;
    final decoder = switch (used) {
      null || '' => null,
      'no' => PictureDecoder.processor,
      _ => PictureDecoder.graphicsChip,
    };
    if (decoder == null) {
      return null;
    }

    final dropped = leftOut.nonNulls.fold(0, (sum, count) => sum + int.parse(count));
    return (decoder: decoder, name: null, dropped: dropped, screenRate: null, tries: null);
  }

  @override
  Future<Arrival> getArrival() async {
    final buffered = _readDuration(await _ask('demuxer-cache-duration'));
    return Arrival(received: _received.round(), buffered: buffered);
  }

  /// mpv says how fast it comes in, and not how much that is.
  double get _received {
    final age = min(_speedAge.elapsedMicroseconds, _speedLifetime.inMicroseconds);
    return _receivedBefore + _speed * age / Duration.microsecondsPerSecond;
  }

  /// This player is opened again for another quality.
  @override
  Future<void> setBitrate(int bitrate) async {}

  /// mpv takes the third power of what it is told.
  @override
  Future<void> setVolume(double volume) => _run(() => _mpv.set('volume', 100 * pow(volume, 1 / 3)));

  @override
  Future<void> close() async {
    if (_calls.isClosed) {
      return;
    }

    _calls.close();
    _subtitles.close();
    _jump = null;
    unawaited(_events.close());
    _player._close(this);
  }

  void _onEvent(MpvEvent event) {
    switch (event) {
      case MpvJumped():
        _isJumping = _isJumpKnown;
        _isOnItsWay = true;
      case MpvLanded():
        _isOnItsWay = false;
        if (!_ready.isCompleted) {
          _ready.complete();
        }
        if (_isJumping) {
          _isJumping = false;
          _endJump();
        }
        _showPicture();
      case MpvEnded(end: MpvEnd.reached):
        _isBrokenOff ? _fail('The connection broke off', isRefusal: false) : _onOver();
      case MpvEnded(end: MpvEnd.failed, :final problem):
        _fail([problem, ?_lastWord].join(': '), isRefusal: problem?.isAboutFile ?? false);
      case MpvEnded(end: MpvEnd.redirected):
        _fail('It only names other files', isRefusal: true);
      case MpvChanged(name: 'video-params', :final value):
        _picture = value == null ? null : jsonDecode(value) as Map<String, Object?>;
        _showPicture();
      case MpvChanged(name: 'vid', value: 'no') when _ready.isCompleted:
        unawaited(_checkPicture());
      case MpvChanged(name: 'seekable', :final value):
        _canSeek = value != 'no';
      case MpvChanged(name: 'cache-speed', :final value):
        _receivedBefore = _received;
        _speedAge.reset();
        _speed = double.tryParse(value ?? '') ?? 0;
      // Once all there is was shown, mpv may forget how far that went, a moment before it says that this is the end.
      case MpvChanged(name: 'demuxer-cache-time', :final value) when value != null || _isOnItsWay:
        _loaded = _readDuration(value);
      case MpvChanged(name: 'duration', :final value):
        _length = _readDuration(value);
      case MpvChanged(:final name, :final value) when MpvSubtitles.watched.contains(name):
        _subtitles.onChange(name, value);
      case _:
    }
  }

  void _hear(String text, {required bool isError}) {
    _lastWord = isError ? text : _lastWord;
    _hadTrouble |= text.startsWith(_aboutConnection);
  }

  /// mpv takes what came before the connection broke off for all there is. A file that is shorter than it says proves
  /// nothing by itself, because some are wrong about that.
  bool get _isBrokenOff {
    final (loaded, length) = (_loaded, _length);
    return _hadTrouble && (loaded == null || length == null || loaded < length - _missingAtEnd);
  }

  /// A jump to the very end ends there, without another picture. Nobody hears of an end before it is told to play.
  void _onOver() {
    _isOver = true;
    if (!_ready.isCompleted) {
      _ready.complete();
    }
    _endJump();
    if (_hasPlayed) {
      _add(const PlayerEnded());
    }
  }

  void _fail(String reason, {required bool isRefusal}) {
    final error = PlayerException(withoutSecrets(reason), isRefusal: isRefusal);
    if (!_ready.isCompleted) {
      return _ready.completeError(error);
    }

    _endJump(error);
    _add(PlayerFailed(error.reason, isRefusal: isRefusal));
  }

  void _add(PlayerEvent event) {
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  /// Without this it would go on with the sound, as if nothing had happened.
  Future<void> _checkPicture() async {
    if (await _hasLostPicture()) {
      _fail('The picture is gone${_lastWord == null ? '' : ': $_lastWord'}', isRefusal: false);
    }
  }

  Future<bool> _hasLostPicture() async {
    final pictures = await _findTracks('video');
    return pictures.isNotEmpty && !pictures.any((track) => track['selected'] == true);
  }

  /// In the order of the file. The cover of an album also counts as a video, but not here.
  Future<List<Map<String, Object?>>> _findTracks(String type) async => [
    for (final track in jsonDecode(await _mpv.get('track-list') ?? '[]') as List<Object?>)
      if (track is Map<String, Object?> && track['type'] == type && track['image'] != true) track,
  ];

  /// Only once the picture of the right place is there.
  void _showPicture() {
    if (!_ready.isCompleted || _calls.isClosed) {
      return;
    }

    _player._pictureSize.value = switch (_picture) {
      {'dw': final int width, 'dh': final int height, 'rotate': final int turned} => displaySize(
        // Phones film upright by saying that the picture has to be turned.
        turned % 180 == 0 ? Size(width.toDouble(), height.toDouble()) : Size(height.toDouble(), width.toDouble()),
        aspectRatio: aspectRatio,
      ),
      _ => null,
    };
  }

  /// Null as well once this is closed.
  Future<String?> _ask(String name) async {
    try {
      return await _run(() => _mpv.get(name));
    } on PlayerException {
      return null;
    }
  }

  /// Ends as soon as this is closed, whatever the player is busy with.
  Future<T> _run<T>(Future<T> Function() command) async {
    try {
      return await _calls.run(command);
    } on MpvProblem catch (problem) {
      throw PlayerException('$problem', isRefusal: problem.isAboutFile);
    } on TimeoutException {
      throw const PlayerException('No answer from the player');
    }
  }

  static String _toSeconds(Duration time) => '${time.inMicroseconds / Duration.microsecondsPerSecond}';

  static Duration? _readDuration(String? seconds) => switch (double.tryParse(seconds ?? '')) {
    final double seconds => Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round()),
    null => null,
  };
}
