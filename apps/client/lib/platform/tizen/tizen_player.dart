import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;
import 'package:video_player_videohole/video_player_platform_interface.dart' as tizen;

import 'tv_facts.dart';

const defaultPrepareLimit = Duration(seconds: 30);

/// Samsung's public player, driven one level below the plugin's controller. The
/// controller seeks and sets a speed on every play, which live streams reject.
class TizenVideoPlayer implements VideoPlayer {
  final _pictureSize = ValueNotifier<Size?>(null);
  final _shape = ValueNotifier(PictureShape.fit);

  @override
  void setPictureShape(PictureShape shape) => _shape.value = shape;

  @override
  Future<PlayerSession> open(Uri uri, {Duration? startBuffer, double? aspectRatio}) async {
    _pictureSize.value = null;
    try {
      final id = await tizen.VideoPlayerPlatform.instance.create(
        tizen.DataSource(
          sourceType: tizen.DataSourceType.network,
          uri: '$uri',
          formatHint: uri.path.endsWith('.m3u8') ? tizen.VideoFormat.hls : null,
          playerOptions: {'prebufferMs': ?startBuffer?.inMilliseconds},
        ),
      );
      return TizenPlayerSession(
        id!,
        onPicture: (size) => _pictureSize.value = size,
        shape: _shape,
        aspectRatio: aspectRatio,
        // Only what is still being made says how much to wait for. Of some channels, the first of it comes late.
        prepareLimit: startBuffer == null ? defaultPrepareLimit : growingWaitLimit,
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
    this.aspectRatio,
    this.prepareLimit = defaultPrepareLimit,
  }) : _onPicture = onPicture,
       _shape = shape {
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
  final _events = StreamController<PlayerEvent>.broadcast();
  final _ready = Completer<void>();
  late final StreamSubscription<tizen.VideoEvent> _subscription;
  bool _isClosed = false;
  Size? _picture;

  /// What was asked for. The player takes a speed only while playing and seeks only at the
  /// normal one, so it goes back to normal for every pause and seek.
  double _speed = 1;
  double _playerSpeed = 1;
  bool _isPlaying = false;

  /// The jump the player is busy with. Until that has answered, it refuses to play and to pause.
  Completer<void>? _jump;

  tizen.VideoPlayerPlatform get _player => tizen.VideoPlayerPlatform.instance;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare() => _run(() async {
    await _player.prepare(_id);
    await _ready.future.timeout(prepareLimit);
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
      await _followSpeed();
      return;
    }

    await _tellSpeed(1);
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
    if (speed == _playerSpeed) {
      return true;
    }

    try {
      await _run(() => _player.setPlaybackSpeed(_id, speed));
      _playerSpeed = speed;
      return true;
    } on PlayerException {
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
  Future<VideoRangeType?> getShownRange() async {
    try {
      return await const TvDevice().getShownRange();
    } on PlatformException {
      return null;
    }
  }

  /// The player says nothing about this, but the TV counts what comes in.
  @override
  Future<Arrival> getArrival() async {
    try {
      return (received: countReceived(await File('/proc/net/dev').readAsString()), buffered: null);
    } on FileSystemException {
      return unknownArrival;
    }
  }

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
      throw PlayerException('${error.code}: ${error.message}');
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
      _ready.completeError(PlayerException(reason));
      return;
    }

    _events.add(PlayerFailed(reason));
  }

  /// The player stretches the picture over the area it is given, so we give it the right shape.
  void _placePicture() {
    final picture = _picture;
    if (picture == null) {
      return;
    }

    final screen = PlatformDispatcher.instance.views.first.physicalSize;
    final area = pictureArea(picture: picture, screen: screen, shape: _shape.value);
    unawaited(
      _player.setDisplayGeometry(_id, area.left.round(), area.top.round(), area.width.round(), area.height.round()),
    );
  }
}

/// How far apart two shapes have to be before they are different ones. The server rounds, by up to 4 %.
const _shapeTolerance = 0.05;

/// The size at which a picture has the right shape. The player counts pixels, and those of DVDs and of many broadcasts
/// are not square. The server makes them square when it scales a video, and otherwise leaves them. So its
/// [aspectRatio] only counts where the two differ.
Size displaySize(Size stored, {required double? aspectRatio}) {
  final isRight = aspectRatio == null || (stored.aspectRatio / aspectRatio - 1).abs() <= _shapeTolerance;
  return stored.isEmpty || isRight ? stored : Size(stored.height * aspectRatio, stored.height);
}

/// Where the picture goes, centred. Zoomed in it reaches past the edges of the screen.
Rect pictureArea({required Size picture, required Size screen, PictureShape shape = PictureShape.fit}) {
  if (picture.isEmpty || shape == PictureShape.stretch) {
    return Offset.zero & screen;
  }

  final (across, down) = (screen.width / picture.width, screen.height / picture.height);
  final scale = shape == PictureShape.fit ? min(across, down) : max(across, down);
  return Alignment.center.inscribe(picture * scale, Offset.zero & screen);
}

/// The TV draws the video behind the app. This leaves a hole for it, and paints the bars.
class TizenVideoView extends StatelessWidget {
  const TizenVideoView({super.key, required this.player});

  final TizenVideoPlayer player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([player._pictureSize, player._shape]),
    builder: (context, _) =>
        CustomPaint(painter: _HolePainter(player._pictureSize.value, player._shape.value), size: Size.infinite),
  );
}

class _HolePainter extends CustomPainter {
  const _HolePainter(this.picture, this.shape);

  final Size? picture;
  final PictureShape shape;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Offset.zero & size;
    canvas.drawRect(screen, Paint()..color = const Color(0xFF000000));
    if (picture case final Size picture) {
      final area = pictureArea(picture: picture, screen: size, shape: shape);
      canvas.drawRect(area.intersect(screen), Paint()..blendMode = BlendMode.clear);
    }
  }

  @override
  bool shouldRepaint(_HolePainter old) => old.picture != picture || old.shape != shape;
}
