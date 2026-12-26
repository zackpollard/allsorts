import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import '../../constants.dart';
import '../../dev/timing.dart';
import '../../picture_area.dart';
import '../shared/network_tables.dart';
import '../shared/player_calls.dart';
import 'player_events.dart';
import 'player_library.dart';
import 'player_window.dart';

/// The player of an LG TV. The TV fetches, unpacks and decodes the film, and shows it in a window behind the app.
class WebosPlayer implements VideoPlayer {
  WebosPlayer({
    required FilmLibrary films,
    required FilmWindow window,
    required String appId,
    this.askShownRange,
    this.changeVolume,
    this.readTable,
  }) : _films = films,
       _window = window,
       _appId = appId {
    _shape.addListener(_placePicture);
    AppLifecycleListener(onHide: _window.onHidden);
  }

  final FilmLibrary _films;
  final FilmWindow _window;

  /// The name that the TV knows the app by.
  final String _appId;

  /// Whether the TV shows HDR right now. Null where it does not say.
  final Future<VideoRangeType?> Function()? askShownRange;

  /// Of the film that has this name for the TV, from 0 to 1.
  final Future<void> Function(String film, double volume)? changeVolume;

  /// How to read what the TV counts. A test puts something else in its place.
  final Future<String> Function(String path)? readTable;

  WebosPlayerSession? _session;

  /// The size of the picture in the file. Where its pixels are not square, it is not the one that it is shown in.
  Size _stored = Size.zero;
  final _pictureSize = ValueNotifier<Size?>(null);
  final _shape = ValueNotifier(PictureShape.fit);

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
    mark(Moment.answered);
    _pictureSize.value = null;
    return _session = WebosPlayerSession._(this, uri, isGrowing: isGrowing, picture: picture, hasSound: hasSound);
  }

  void _show(WebosPlayerSession session, Size? stored, {double? aspectRatio}) {
    if (session == _session) {
      _stored = stored ?? Size.zero;
      _pictureSize.value = stored == null ? null : displaySize(stored, aspectRatio: aspectRatio);
      _placePicture();
    }
  }

  /// The TV may take no place that reaches beyond the screen, so of a zoomed picture it is told which part to show.
  void _placePicture() {
    final picture = _pictureSize.value;
    if (picture == null) {
      return;
    }

    final screen = Offset.zero & PlatformDispatcher.instance.views.first.physicalSize;
    final area = pictureArea(picture: picture, screen: screen.size, shape: _shape.value);
    final place = area.intersect(screen);
    final (across, down) = (_stored.width / area.width, _stored.height / area.height);
    final part = Rect.fromLTWH(
      (place.left - area.left) * across,
      (place.top - area.top) * down,
      place.width * across,
      place.height * down,
    );
    unawaited(_window.show(part, place: place));
  }
}

class WebosPlayerSession implements PlayerSession {
  WebosPlayerSession._(
    this._player,
    this._uri, {
    required bool isGrowing,
    required ExpectedPicture? picture,
    required bool hasSound,
  }) : _prepareLimit = isGrowing ? growingWaitLimit : defaultPrepareLimit,
       _expected = picture,
       _hasSound = hasSound,
       _network = NetworkTables(_uri, read: _player.readTable) {
    // Nobody may be waiting for it when it fails.
    _loaded.future.ignore();
  }

  /// Longer than anyone waits for a jump. Whoever asked for it knows better when to give up.
  static const _seekTimeout = Duration(seconds: 45);

  /// A no to another speed comes after the answer, and a yes never.
  static const _speedRefusal = Duration(milliseconds: 500);

  /// Where it is, the TV also says by itself.
  static const _positionLimit = Duration(seconds: 1);

  /// How long to wait for the TV to say how large the picture is, before the film is shown in the size it should have.
  static const _sizeLimit = Duration(seconds: 2);
  static const _usualSize = Size(1920, 1080);

  /// The TV says that nothing more comes up to this long before the last of it was seen, as LG's own player goes by.
  static const _longestRest = Duration(seconds: 1);

  /// The TV may take a moment to change over to HDR.
  static const _shownAgain = Duration(seconds: 2);

  /// How far from where it was told to begin the TV may do so. It goes to a picture that stands by itself.
  static const _nearStart = Duration(seconds: 15);

  /// How far a film can have come from where it was sent when the TV names a time from there for the first time.
  static const _rightBehind = Duration(seconds: 2);

  final WebosPlayer _player;
  final Uri _uri;
  final Duration _prepareLimit;
  final ExpectedPicture? _expected;
  final bool _hasSound;
  final NetworkTables _network;

  final _events = StreamController<PlayerEvent>.broadcast();
  final _calls = PlayerCalls();

  /// Completes with the name that the TV has for the film.
  final _loaded = Completer<String?>();
  Future<int>? _taking;
  int? _place;

  /// Where it was told to begin, until somebody goes elsewhere.
  Duration? _start;
  bool _isPlaying = false;
  bool _hasPlayed = false;
  bool _isOver = false;
  double _speed = 1;
  double _toldSpeed = 1;
  double _volume = 1;

  /// As the TV said last.
  Duration _position = Duration.zero;

  /// Where it was sent, or will begin, until the TV names a time from there. Until then its library names the place before.
  Duration? _sentTo;

  /// How often it stands still for want of what comes next. After two jumps that may be twice at a time.
  int _waits = 0;
  Duration? _buffered;
  FilmContents? _contents;
  Size? _size;
  VideoRangeType? _hdr;

  /// What the TV says that it shows. Once that is a kind of HDR, it stays so for as long as the picture is the same one.
  Future<VideoRangeType?>? _shown;
  Timer? _askAgain;

  /// The TV does not say which jump it is done with, so there is one at a time. Of those that wait only the last is made.
  Duration? _wanted;
  Future<void>? _jumping;
  Completer<void>? _jump;
  Duration _target = Duration.zero;
  Completer<void>? _refusedSpeed;
  Timer? _waitForSize;
  Timer? _ending;

  bool get _isClosed => _calls.isClosed;
  bool get _isPieceList => _uri.path.endsWith('.m3u8');

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare({Duration? start}) async {
    final films = _player._films;
    final window = await _run(() => _player._window.open(isFree: films.isEmpty));
    if (window.isEmpty && _expected != null) {
      throw const PlayerException('The TV has no window for the picture');
    }

    _place = await _run(() => _taking = films.take(window, _onEvent));
    final from = _start = _position = start ?? Duration.zero;
    await _ask(
      FilmCall.load,
      text: '$_uri',
      options: jsonEncode(_describe(window: window, start: from)),
    );
    await _run(() => _loaded.future, limit: _prepareLimit);
    if (_expected != null) {
      _size == null ? _waitForSize = Timer(_sizeLimit, () => _showPicture(_size ?? _usualSize)) : _showPicture(_size!);
    }
    mark(Moment.opened);
  }

  /// The names are LG's (https://webostv.developer.lge.com/develop/guides/mediaoption-parameter), and those of the headers are
  /// from its open browser. What signs somebody in is in the address.
  Map<String, Object?> _describe({required String window, required Duration start}) => {
    if (_isPieceList) 'mediaTransportType': 'HLS',
    'option': {
      'appId': _player._appId,
      if (window.isNotEmpty) 'windowId': window,
      if (_isPieceList) 'useSeekableRanges': true,
      'transmission': {
        if (start > Duration.zero) 'playTime': {'start': start.inMilliseconds},
        'httpHeader': {'userAgent': videoAgent},
      },
    },
  };

  void _showPicture(Size size) => _player._show(this, size, aspectRatio: _expected?.aspectRatio);

  @override
  Future<void> play() async {
    _isPlaying = _hasPlayed = true;
    await _ask(FilmCall.play);
    if (_isOver) {
      return _end();
    }

    unawaited(markMoving(getPosition));
    unawaited(_followSpeed());
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    await _ask(FilmCall.pause);
  }

  @override
  Future<void> seek(Duration position) async {
    final isFirst = _start == position && !_hasPlayed;
    _start = null;
    if (isFirst && ((await getPosition()) - position).abs() < _nearStart) {
      return;
    }

    _wanted = position;
    await (_jumping ??= _jumpOn().whenComplete(() => _jumping = null));
  }

  Future<void> _jumpOn() async {
    for (var position = _wanted; position != null; position = _wanted) {
      _wanted = null;
      try {
        await _jumpTo(position);
      } on PlayerException {
        if (_wanted == null || _isClosed) {
          rethrow;
        }
      }
    }
  }

  Future<void> _jumpTo(Duration position) async {
    final jump = _jump = Completer();
    _target = position;
    jump.future.ignore();
    _isOver = false;
    _ending?.cancel();
    _ending = null;
    try {
      await _ask(FilmCall.seek, value: position.inMilliseconds);
      await _run(() => jump.future, limit: _seekTimeout);
      _position = _sentTo = position;
    } finally {
      _jump = null;
    }
  }

  @override
  Future<List<InnerTrack>> listSubtitles() async => const [];

  @override
  Stream<List<InnerPiece>> readSubtitles(int place) => const Stream.empty();

  @override
  Future<bool> selectAudio(int? Function(int count) find) async {
    final ordinal = find(_contents?.sounds ?? 0);
    if (ordinal == null) {
      return false;
    }

    try {
      await _ask(FilmCall.sound, value: ordinal);
      return true;
    } on PlayerException {
      return false;
    }
  }

  @override
  Future<bool> setSpeed(double speed) async {
    _speed = speed;
    return !_isPlaying || await _followSpeed();
  }

  /// The TV is told of a speed only while it plays: it might take that for a wish to play.
  Future<bool> _followSpeed() async {
    final (before, speed) = (_toldSpeed, _speed);
    if (speed == before) {
      return true;
    }

    _toldSpeed = speed;
    final refused = _refusedSpeed = Completer();
    try {
      await _ask(FilmCall.speed, value: (speed * 1000).round());
      await _run(() => refused.future, limit: _speedRefusal);
    } on _TooLate {
      return true;
    } on PlayerException {
      // As with a no that comes after the answer.
    }
    _toldSpeed = before;
    // Whoever asked hears of it now, and nobody would if it was tried again. Somebody may want another one already.
    _speed = _speed == speed ? before : _speed;
    return false;
  }

  @override
  Future<Duration> getPosition() async {
    if (_sentTo case final Duration place) {
      return _run(() async => place);
    }

    try {
      return _position = Duration(milliseconds: await _ask(FilmCall.position, limit: _positionLimit));
    } on PlayerException {
      if (_isClosed || _place == null) {
        rethrow;
      }

      return _position;
    }
  }

  @override
  Future<ShownRange?> getShownRange() async {
    final range = _isClosed ? null : await (_shown ??= _askShown());
    if (range == null) {
      return null;
    }

    // The TV may have one word for the two of them.
    final isHlg = range == VideoRangeType.hdr10 && _hdr == VideoRangeType.hlg;
    return (range: isHlg ? VideoRangeType.hlg : range, isConverted: false);
  }

  Future<VideoRangeType?> _askShown() async {
    final range = await _player.askShownRange?.call();
    if (range == null && !_isClosed) {
      _askAgain?.cancel();
      _askAgain = Timer(_shownAgain, () => _shown = null);
    }
    return range;
  }

  /// A TV always has a chip for this, and says nothing about it.
  @override
  Future<PictureWork?> getPictureWork() async => null;

  @override
  Future<Arrival> getArrival() async {
    if (_isClosed) {
      return const Arrival();
    }

    final (:received, :waiting) = await _network.look();
    return Arrival(received: received, waiting: waiting, buffered: _buffered);
  }

  /// This player is opened again for another quality.
  @override
  Future<void> setBitrate(int bitrate) async {}

  @override
  Future<void> setVolume(double volume) async {
    final (change, film) = (_player.changeVolume, _loaded.isCompleted ? await _loaded.future : null);
    if (volume == _volume || change == null || film == null || _isClosed) {
      return;
    }

    _volume = volume;
    // Whoever makes it louder bit by bit does not wait for the TV.
    unawaited(change(film, volume));
  }

  /// Completes when the film is gone from the TV, or as soon as nobody should wait for that any longer.
  @override
  Future<void> close() async {
    if (_isClosed) {
      return;
    }

    _calls.close();
    _waitForSize?.cancel();
    _ending?.cancel();
    _askAgain?.cancel();
    _player._show(this, null);
    unawaited(_events.close());
    try {
      if (await _taking case final int place) {
        await _player._films.release(place);
      }
    } on PlayerException {
      // It never got a place.
    }
  }

  void _onEvent(String json) {
    if (_isClosed) {
      return;
    }

    switch (readFilmEvent(json)) {
      case FilmLoaded(:final name):
        _onLoaded(name);
      case FilmJumped():
        _finish(_jump);
      case FilmEnded():
        _onOver();
      case FilmWait(:final isOver):
        _waits = isOver ? max(0, _waits - 1) : _waits + 1;
      case FilmTime(:final position):
        _onTime(position);
      case final FilmContents contents:
        _contents = contents;
        _refuseWhatLacks(contents);
      case FilmPicture(:final size, :final hdr):
        _size = size;
        _hdr = hdr;
        _shown = null;
        if (_loaded.isCompleted && _expected != null) {
          _waitForSize?.cancel();
          _showPicture(size);
        }
      case FilmBuffer(:final ahead):
        final left = (_contents?.duration ?? Duration.zero) - _position;
        _buffered = ahead ?? (left > Duration.zero ? left : null);
      case final FilmProblem problem:
        _onProblem(problem);
      case null:
    }
  }

  void _onLoaded(String? name) {
    if (!_loaded.isCompleted) {
      _loaded.complete(name);
    }
  }

  /// During a jump, and until there is enough to go on from there, this may still be about the place before. Right behind the
  /// place where it was sent, it is not, even if the TV never says that it goes on.
  void _onTime(Duration position) {
    final way = position - (_sentTo ?? position);
    final hasLanded = _waits == 0 || (way >= Duration.zero && way < _rightBehind);
    if (_jump != null || !hasLanded) {
      return;
    }

    _position = position;
    _sentTo = _loaded.isCompleted ? null : position;
  }

  /// What is told to begin past its end may be over at once. Nobody hears of an end before it is told to play.
  void _onOver() {
    if (_jump != null && _target + _longestRest < (_contents?.duration ?? Duration.zero)) {
      // That was about where it was before the jump.
      return;
    }

    // A jump to the end may land nowhere else.
    _finish(_jump);
    _isOver = true;
    _onLoaded(null);
    if (_hasPlayed) {
      _end();
    }
  }

  void _finish(Completer<void>? waiting) {
    if (waiting != null && !waiting.isCompleted) {
      waiting.complete();
    }
  }

  void _end() => _ending ??= Timer(_findRest(), () => _events.add(const PlayerEnded()));

  Duration _findRest() {
    final rest = (_contents?.duration ?? Duration.zero) - _position;
    if (rest <= Duration.zero) {
      return Duration.zero;
    }

    return rest < _longestRest ? rest : _longestRest;
  }

  /// The TV plays the sound of a film whose picture it does not know, and the other way round. A list of pieces does not say
  /// what is in them.
  void _refuseWhatLacks(FilmContents contents) {
    if (_isPieceList) {
      return;
    }

    if (_expected != null && contents.pictures == 0) {
      _fail('The TV finds no picture in it', FilmTrouble.refusal);
    } else if (_hasSound && contents.sounds == 0) {
      _fail('The TV finds no sound in it', FilmTrouble.refusal);
    }
  }

  void _onProblem(FilmProblem problem) {
    final reason = withoutSecrets(problem.reason);
    switch (problem.trouble) {
      case FilmTrouble.none:
        break;
      case FilmTrouble.jump:
        final jump = _jump;
        if (jump != null && !jump.isCompleted) {
          jump.completeError(PlayerException(reason));
        }
      case FilmTrouble.speed:
        _finish(_refusedSpeed);
      case final trouble:
        _fail(reason, trouble);
    }
  }

  void _fail(String reason, FilmTrouble trouble) {
    final isRefusal = trouble == FilmTrouble.refusal;
    if (!_loaded.isCompleted) {
      return _loaded.completeError(PlayerException(reason, isRefusal: isRefusal));
    }

    _events.add(PlayerFailed(reason, isRefusal: isRefusal, isDecoderLost: trouble == FilmTrouble.decoderLoss));
  }

  Future<int> _ask(
    FilmCall call, {
    String text = '',
    String options = '',
    int value = 0,
    Duration limit = filmCallLimit,
  }) => _run(() {
    final place = _place;
    if (place == null) {
      throw const PlayerException('It is not open yet');
    }

    return _player._films.ask(call, place: place, text: text, options: options, value: value, limit: limit);
  });

  /// Ends as soon as this is closed, whatever the TV is busy with.
  Future<T> _run<T>(Future<T> Function() call, {Duration? limit}) async {
    try {
      return await _calls.run(() => limit == null ? call() : call().timeout(limit));
    } on TimeoutException {
      throw const _TooLate();
    }
  }
}

class _TooLate extends PlayerException {
  const _TooLate() : super('No answer from the player');
}
