import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../picture_area.dart';
import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_player.dart';
import '../shared/video_hole.dart';

/// The picture of mpv on a layer of its own below the app, which `windows/runner/video_layer.cc` puts together with it.
/// Only so does a display get HDR as it is.
class VideoLayer implements MpvScreen {
  /// [shaders] is where mpv keeps what it made for the graphics chip, so that only the first video ever waits for that.
  VideoLayer({required Directory shaders}) : _shaders = shaders {
    _channel.setMethodCallHandler((call) async => _isInHdr = call.arguments as bool);
  }

  /// How mpv has to be told to draw here.
  static const options = {
    'vo': 'gpu-next',
    'gpu-context': 'd3d11',
    'd3d11-output-mode': 'composition',
    'hwdec': 'auto-safe',
  };

  static const _channel = MethodChannel('client/video');

  /// What mpv calls the surface it draws on, and the size of that.
  static const _surface = 'display-swapchain', _size = 'd3d11-composition-size';

  /// By then, whoever drags the edge of the window has stopped. Until then the last size is stretched.
  static const _patience = Duration(milliseconds: 100);

  /// For as long as the window is put away and has none. Without a size, mpv would not start to draw at all.
  static const _sizeOutOfSight = Size(1280, 720);

  final Directory _shaders;
  late final Mpv _mpv;
  List<int>? _place;
  Timer? _sizing;

  /// Whether the display that the window is on gets HDR from Windows right now.
  bool get isInHdr => _isInHdr;
  bool _isInHdr = false;

  Future<void> findHdr() async => _isInHdr = (await _channel.invokeMethod<bool>('isInHdr'))!;

  @override
  Future<void> attach(Mpv mpv) async {
    // The runner changes it for a moment.
    final size = WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;
    final Size(:width, :height) = size.isEmpty ? _sizeOutOfSight : size;
    final int? window;
    try {
      window = await _channel.invokeMethod<int>('attach');
    } on PlatformException catch (error) {
      throw PlayerException('Nothing to draw on: ${error.message}');
    }

    _mpv = mpv;
    await [
      // Tells mpv which display it is on.
      mpv.set('wid', window!),
      mpv.set('gpu-shader-cache-dir', _shaders.path),
      // Most videos fill the window, and then this stays so.
      _setSize(width.round(), height.round()),
    ].wait;
    mpv.watch(_surface);
  }

  Future<void> _setSize(int width, int height) => _mpv.set(_size, '${width}x$height');

  @override
  void onChange(MpvChanged change) {
    if (change case MpvChanged(name: _surface, value: String())) {
      unawaited(_showSurface());
    }
  }

  /// mpv would give its surface back when the video ends. Kept, it also saves the next one the time to make another. So
  /// that comes first, and nobody uses one that is gone already.
  Future<void> _showSurface() async {
    await _mpv.set('force-window', 'yes');
    if (await _mpv.get(_surface) case final String address) {
      await _channel.invokeMethod<void>('show', int.parse(address));
    }
  }

  /// Shows the video at [area], in points of the display. That is empty while the window is put away.
  void place(Rect area) {
    if (area.isEmpty) {
      return;
    }

    final sides = [area.left, area.top, area.right, area.bottom].map((side) => side.round()).toList();
    if (listEquals(sides, _place)) {
      return;
    }

    final isFirst = _place == null;
    _place = sides;
    unawaited(_channel.invokeMethod<void>('place', Int32List.fromList(sides)));
    final [left, top, right, bottom] = sides;
    _sizing?.cancel();
    _sizing = Timer(isFirst ? Duration.zero : _patience, () => unawaited(_setSize(right - left, bottom - top)));
  }

  @override
  void clear() {
    _place = null;
    _sizing?.cancel();
    unawaited(_channel.invokeMethod<void>('clear'));
  }
}

/// Leaves a hole in the app for the video, and has [layer] put it there.
class LayeredVideo extends StatefulWidget {
  const LayeredVideo({super.key, required this.layer, required this.picture, required this.shape});

  final VideoLayer layer;

  /// The size of the picture. Null while there is none.
  final ValueListenable<Size?> picture;
  final ValueListenable<PictureShape> shape;

  @override
  State<LayeredVideo> createState() => _LayeredVideoState();
}

class _LayeredVideoState extends State<LayeredVideo> {
  late final Listenable _changes = Listenable.merge([widget.picture, widget.shape]);
  Rect? _frame;

  @override
  void initState() {
    super.initState();
    _changes.addListener(_place);
  }

  @override
  void dispose() {
    _changes.removeListener(_place);
    super.dispose();
  }

  void _place() {
    if ((widget.picture.value, _frame) case (final Size picture, final Rect frame)) {
      final area = pictureArea(picture: picture, screen: frame.size, shape: widget.shape.value);
      widget.layer.place(area.shift(frame.topLeft));
    }
  }

  @override
  Widget build(BuildContext context) => VideoHole(
    picture: widget.picture,
    shape: widget.shape,
    onFrame: (frame) {
      _frame = frame;
      _place();
    },
  );
}
