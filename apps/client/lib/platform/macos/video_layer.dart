import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_player.dart';
import '../shared/video_hole.dart';

/// The picture of mpv on a layer of its own, which `macos/Runner/VideoView.swift` has below the app. Only there can it be
/// brighter than the white of the app.
class VideoLayer implements MpvScreen {
  VideoLayer._();

  static Future<VideoLayer> open() async {
    final layer = VideoLayer._();
    _channel.setMethodCallHandler((call) async => layer._onScreen(isHdr: call.arguments as bool));
    layer._isHdr = await _channel.invokeMethod<bool>('isHdr') ?? false;
    return layer;
  }

  /// How mpv has to be told to draw here. Its pictures are seen 20 ms after their time, so the sound waits for them.
  static const options = {'vo': 'libmpv', 'hwdec': 'auto-safe', 'audio-delay': '0.02'};

  static const _channel = MethodChannel('client/video');

  /// mpv leaves the light of a video in HDR as it is. macOS knows what this screen can do right now, and fits it to that.
  static const _hdrOptions = {'target-trc': 'pq', 'target-prim': 'bt.2020'};
  static const _ordinaryOptions = {'target-trc': 'auto', 'target-prim': 'auto'};

  /// The most light that PQ can hold, in nits. mpv names it for a video that says nothing, and no film is made for it. macOS
  /// would make the whole film darker.
  static const _mostInPq = 10000;

  Mpv? _mpv;
  bool _isHdr = false;

  /// What mpv says of the picture. Empty before the first one.
  Map<String, Object?> _picture = const {};

  /// The brightest light it is drawn for, in nits. Null for ordinary colours, and 0 where the video does not say.
  double? _brightest;
  Future<void> _adapting = Future.value();

  /// The kinds of HDR that the screen shows which the window is on.
  List<VideoRangeType> get hdr => _isHdr ? const [VideoRangeType.hdr10, VideoRangeType.hlg] : const [];

  /// Where in the window the app leaves a hole for the picture. Null until it says so.
  final _frame = ValueNotifier<Rect?>(null);

  /// See [VideoHole.onFrame].
  void moveTo(Rect frame) => _frame.value = frame;

  /// Has the picture put where the app leaves a hole for it, and only once it is in the right light.
  void follow(MpvPlayer player) {
    Future<void> place() async {
      await _adapting;
      if (player.pictureSize.value case final size?) {
        await _channel.invokeMethod<void>('place', [
          size.width,
          size.height,
          player.shape.value.name,
          if (partOfWindow(_frame.value) case final part?) ...[part.left, part.top, part.width, part.height],
        ]);
      }
    }

    Listenable.merge([player.pictureSize, player.shape, _frame]).addListener(place);
  }

  @override
  Future<void> attach(Mpv mpv) async {
    try {
      await _channel.invokeMethod<void>('attach', mpv.address);
    } on PlatformException catch (error) {
      throw PlayerException('Nothing to draw on: ${error.message}');
    }
    _mpv = mpv;
  }

  @override
  void clear() => unawaited(_channel.invokeMethod<void>('clear'));

  @override
  void onChange(MpvChanged change) {
    if (change case MpvChanged(name: 'video-params', :final value?)) {
      final picture = jsonDecode(value) as Map<String, Object?>;
      // At first mpv knows nothing but the size.
      if (picture['gamma'] != null) {
        _picture = picture;
        _adapt();
      }
    }
  }

  /// The window has gone to another screen, or that one was set up anew.
  void _onScreen({required bool isHdr}) {
    _isHdr = isHdr;
    _adapt();
  }

  void _adapt() {
    final brightest = _isHdr && const {'pq', 'hlg'}.contains(_picture['gamma']) ? _findBrightest(_picture) : null;
    if (brightest != _brightest) {
      _adapting = _change(_brightest = brightest);
    }
  }

  /// First mpv, so that whatever is drawn once the layer has changed is right.
  Future<void> _change(double? brightest) async {
    final options = brightest == null ? _ordinaryOptions : _hdrOptions;
    await [for (final MapEntry(:key, :value) in options.entries) _mpv!.set(key, value)].wait;
    await _channel.invokeMethod<void>('adapt', brightest);
  }

  /// The brightest point of the film where its makers looked for that, or else what the screen they made it on could do.
  static double _findBrightest(Map<String, Object?> picture) => switch (picture) {
    {'max-cll': final num found} when found > 0 => found.toDouble(),
    {'max-luma': final num most} when most < _mostInPq => most.toDouble(),
    _ => 0,
  };
}
