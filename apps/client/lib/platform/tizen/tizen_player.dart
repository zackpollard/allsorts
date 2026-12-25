import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_videohole/video_player_platform_interface.dart' as tizen;

import '../../constants.dart';
import '../../dev/timing.dart';
import '../../picture_area.dart';
import 'tv_facts.dart';

/// Samsung's public player, driven one level below the plugin's controller. The
/// controller seeks and sets a speed on every play, which live streams reject.
class TizenVideoPlayer implements VideoPlayer {
  /// How much of a video has to be there before the picture comes. The player itself wants 15 seconds, which takes long
  /// on a slow line. With 2 seconds, a news channel stood still now and then.
  static const _startBuffer = Duration(seconds: 3);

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
    _pictureSize.value = null;
    mark(Moment.answered);
    try {
      final id = await tizen.VideoPlayerPlatform.instance.create(
        tizen.DataSource(
          sourceType: tizen.DataSourceType.network,
          uri: '$uri',
          formatHint: uri.path.endsWith('.m3u8') ? tizen.VideoFormat.hls : null,
          httpHeaders: const {'User-Agent': videoAgent},
          playerOptions: {
            'prebufferMs': _startBuffer.inMilliseconds,
            // The player counts a jump as running dry too, so this may not be much.
            'rebufferMs': (isGrowing ? _startBuffer : restartBuffer).inMilliseconds,
          },
        ),
      );
      return TizenPlayerSession(
        id!,
        onPicture: (size) => _pictureSize.value = size,
        shape: _shape,
        server: uri,
        aspectRatio: picture?.aspectRatio,
        // Only what is still being made says how much to wait for. Of some channels, the first of it comes late.
        prepareLimit: isGrowing ? growingWaitLimit : defaultPrepareLimit,
      );
    } on PlatformException catch (error) {
      throw PlayerException('${error.message}');
    }
  }
}

class TizenPlayerSession implements PlayerSession {
  TizenPlayerSession(
    this._id, {
    required ValueChanged<Size> onPicture,
    required ValueListenable<PictureShape> shape,
    required Uri server,
    this.aspectRatio,
    this.prepareLimit = defaultPrepareLimit,
    Future<String> Function(String path) readTable = _readTable,
  }) : _onPicture = onPicture,
       _shape = shape,
       _server = server,
       _read = readTable {
    // Nobody waits for this before `prepare`, but the player may already fail.
    _ready.future.ignore();
    _subscription = _player.videoEventsFor(_id).listen(_onEvent, onError: _onError);
    _shape.addListener(_placePicture);
  }

  /// Longer than anyone waits for a jump. Whoever asked for it knows better when to give up.
  static const _seekTimeout = Duration(seconds: 45);

  final int _id;

  /// See [VideoPlayer.open].
  final double? aspectRatio;

  /// How long a video may take to be ready.
  final Duration prepareLimit;
  final ValueChanged<Size> _onPicture;
  final ValueListenable<PictureShape> _shape;

  final Uri _server;
  final Future<String> Function(String path) _read;

  /// Where that is. Null as long as nobody knows.
  List<InternetAddress>? _addresses;
  late final Future<void> _search = _findAddresses();
  final _events = StreamController<PlayerEvent>.broadcast();
  final _ready = Completer<void>();
  late final StreamSubscription<tizen.VideoEvent> _subscription;
  bool _isClosed = false;
  Size? _picture;

  /// What was asked for. The player takes a speed only while playing and seeks only at the
  /// normal one, so it goes back to normal for every pause and seek.
  double _speed = 1;

  /// The one the player was told last, and the one it last agreed to. It may take long to answer, and does everything in
  /// the order it was told.
  double _toldSpeed = 1;
  double _playerSpeed = 1;
  bool _isPlaying = false;

  /// The jump the player is busy with. Until that has answered, it refuses to play and to pause.
  Completer<void>? _jump;

  tizen.VideoPlayerPlatform get _player => tizen.VideoPlayerPlatform.instance;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  /// This one always begins at the beginning.
  @override
  Future<void> prepare({Duration? start}) => _run(() async {
    await _player.prepare(_id);
    await _ready.future.timeout(prepareLimit);
    mark(Moment.opened);
  });

  @override
  Future<void> play() {
    _isPlaying = true;
    return _followPlaying();
  }

  @override
  Future<void> pause() {
    _isPlaying = false;
    return _followPlaying();
  }

  /// Tells the player what was asked for last. It does not mind hearing the same twice.
  Future<void> _followPlaying() async {
    await _jump?.future;
    if (_isPlaying) {
      await _run(() => _player.play(_id));
      unawaited(markMoving(getPosition));
      await _followSpeed();
      return;
    }

    await _tellSpeed(1);
    // The player may have taken long over that, and someone may want something else by now.
    if (_isPlaying || _jump != null) {
      return _followPlaying();
    }

    await _run(() => _player.pause(_id));
  }

  @override
  Future<void> seek(Duration position) async {
    final jump = _jump = Completer();
    try {
      await _tellSpeed(1);
      await _run(() => _player.seekTo(_id, position).timeout(_seekTimeout));
    } finally {
      _endJump(jump);
      await _followSpeed();
    }
  }

  void _endJump(Completer<void> jump) {
    if (_jump == jump) {
      _jump = null;
      jump.complete();
    }
  }

  @override
  Future<bool> setSpeed(double speed) {
    _speed = speed;
    return _followSpeed();
  }

  Future<bool> _followSpeed() async => !_isPlaying || _jump != null || await _tellSpeed(_speed);

  Future<bool> _tellSpeed(double speed) async {
    if (speed == _toldSpeed) {
      return true;
    }

    _toldSpeed = speed;
    try {
      await _run(() => _player.setPlaybackSpeed(_id, speed));
      _playerSpeed = speed;
      return true;
    } on PlayerException {
      if (_toldSpeed == speed) {
        _toldSpeed = _playerSpeed;
      }
      return false;
    }
  }

  @override
  Future<bool> selectAudio(int? Function(int count) find) async {
    await _jump?.future;
    try {
      final tracks = await _run(() => _player.getAudioTracks(_id));
      final ordinal = find(tracks.length);
      return ordinal != null && await _run(() => _player.setTrackSelection(_id, tracks[ordinal]));
    } on PlayerException {
      return false;
    }
  }

  @override
  Future<Duration> getPosition() => _run(() => _player.getPosition(_id));

  @override
  Future<ShownRange?> getShownRange() async {
    try {
      final range = await const TvDevice().getShownRange();
      return range == null ? null : (range: range, isConverted: false);
    } on PlatformException {
      return null;
    }
  }

  /// A TV always has a chip for this, and says nothing about it.
  @override
  Future<PictureWork?> getPictureWork() async => null;

  /// The player says nothing about this, but the TV counts what comes in, and knows what waits in its connections.
  @override
  Future<Arrival> getArrival() async {
    // This takes long when the line is gone, and that is when the rest matters most.
    unawaited(_search);
    final [counters, connections, newerConnections] = await Future.wait(
      const ['/proc/net/dev', '/proc/net/tcp', '/proc/net/tcp6'].map(_read),
    );
    return Arrival(
      received: countReceived(counters),
      waiting: findWaiting('$connections\n$newerConnections', port: _server.port, addresses: _addresses),
    );
  }

  Future<void> _findAddresses() async {
    try {
      _addresses = await InternetAddress.lookup(_server.host);
    } on SocketException {
      // Then the port has to do.
    }
  }

  static Future<String> _readTable(String path) async {
    try {
      return await File(path).readAsString();
    } on FileSystemException {
      return '';
    }
  }

  /// This player is opened again for another quality.
  @override
  Future<void> setBitrate(int bitrate) async {}

  @override
  Future<void> setVolume(double volume) => _run(() => _player.setVolume(_id, volume));

  @override
  Future<void> close() async {
    if (_isClosed) {
      return;
    }

    _isClosed = true;
    if (_jump case final Completer<void> jump) {
      _endJump(jump);
    }
    _shape.removeListener(_placePicture);
    if (!_ready.isCompleted) {
      _ready.completeError(const PlayerException('Closed'));
    }
    unawaited(_subscription.cancel());
    unawaited(_events.close());
    await _player.dispose(_id);
  }

  Future<T> _run<T>(Future<T> Function() command) async {
    if (_isClosed) {
      throw const PlayerException('Closed');
    }

    try {
      return await command();
    } on PlatformException catch (error) {
      final reason = '${error.code}: ${error.message}';
      throw PlayerException(reason, isRefusal: _isRefusal(reason));
    } on TimeoutException {
      throw const PlayerException('No answer from the player');
    }
  }

  void _onEvent(tizen.VideoEvent event) {
    switch (event.eventType) {
      case tizen.VideoEventType.initialized:
        _picture = displaySize(event.size ?? Size.zero, aspectRatio: aspectRatio);
        _onPicture(_picture!);
        _placePicture();
        if (!_ready.isCompleted) {
          _ready.complete();
        }
      case tizen.VideoEventType.completed:
        _events.add(const PlayerEnded());
      case _:
    }
  }

  void _onError(Object error) {
    final reason = error is PlatformException ? '${error.message}' : '$error';
    if (!_ready.isCompleted) {
      _ready.completeError(PlayerException(reason, isRefusal: _isRefusal(reason)));
      return;
    }

    _events.add(PlayerFailed(reason, isRefusal: _isRefusal(reason)));
  }

  /// The TV says "Not supported format", or that it does not support the codec of the sound or the picture.
  static bool _isRefusal(String reason) => reason.toLowerCase().contains('not supported');

  /// The player stretches the picture over the area it is given, so we give it the right shape.
  void _placePicture() {
    final picture = _picture;
    if (picture == null) {
      return;
    }

    final screen = PlatformDispatcher.instance.views.first.physicalSize;
    final area = pictureArea(picture: picture, screen: screen, shape: _shape.value);
    // It is told again with the next shape. One that is going away has no use for it.
    _run(
      () =>
          _player.setDisplayGeometry(_id, area.left.round(), area.top.round(), area.width.round(), area.height.round()),
    ).ignore();
  }
}
