import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../picture_area.dart';
import '../../scope.dart';

/// Draws subtitles that are pictures where the film has them.
class PgsView extends StatefulWidget {
  const PgsView({
    super.key,
    required this.cue,
    required this.source,
    this.shape = PictureShape.fit,
    this.insets = EdgeInsets.zero,
  });

  final PgsCue? cue;

  /// The video they belong to.
  final MediaSourceInfo? source;
  final PictureShape shape;

  /// Room taken by whatever else is at the bottom, and by a menu at the side.
  final EdgeInsets insets;

  @override
  State<PgsView> createState() => _PgsViewState();
}

class _PgsViewState extends State<PgsView> {
  /// Between the pictures and whatever they had to move away from.
  static const _gap = 16.0;

  /// What is on screen. It stays there until the images of the next one are ready.
  PgsCue? _shown;
  List<ui.Image?> _images = const [];

  /// The one whose images are being made. When something else comes meanwhile it waits, so that quick changes, as in
  /// a fade, are all seen on a slow TV.
  PgsCue? _awaited;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(PgsView old) {
    super.didUpdateWidget(old);
    _follow();
  }

  @override
  void dispose() {
    _awaited = null;
    _show(null, const []);
    super.dispose();
  }

  void _follow() {
    final cue = widget.cue;
    if (cue == null || cue.pictures.isEmpty) {
      _awaited = null;
      _show(null, const []);
    } else if (_awaited == null && cue != _shown) {
      unawaited(_prepare(cue));
    }
  }

  Future<void> _prepare(PgsCue cue) async {
    _awaited = cue;
    final images = await Future.wait(cue.pictures.map(_decode));
    if (_awaited != cue) {
      _dispose(images);
      return;
    }

    _awaited = null;
    setState(() => _show(cue, images));
    _follow();
  }

  /// Null when it cannot be made, so that one picture never holds up those after it.
  Future<ui.Image?> _decode(PgsPicture picture) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(picture.unpack());
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: picture.width,
        height: picture.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      final codec = await descriptor.instantiateCodec();
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
      return image;
    } on Exception catch (error) {
      if (mounted) {
        ServicesScope.of(context).logger.debug('No picture for these subtitles: $error');
      }
      return null;
    }
  }

  void _show(PgsCue? cue, List<ui.Image?> images) {
    _dispose(_images);
    _shown = cue;
    _images = images;
  }

  static void _dispose(List<ui.Image?> images) {
    for (final image in images) {
      image?.dispose();
    }
  }

  /// Where nothing is in the way, and nothing is cut off as the edges of a zoomed video are.
  Rect _findFree(Size screen) {
    final insets = widget.insets;
    double gap(double taken) => taken > 0 || widget.shape != PictureShape.fit ? _gap : 0;
    final gaps = EdgeInsets.symmetric(horizontal: gap(insets.horizontal), vertical: gap(insets.vertical));
    return (insets + gaps).deflateRect(Offset.zero & screen);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final shown = _shown;
      if (shown == null) {
        return const SizedBox.shrink();
      }

      final screen = constraints.biggest;
      final places = placeSubtitles(
        shown,
        frame: filmFrame(shown, source: widget.source, screen: screen, shape: widget.shape),
        free: _findFree(screen),
      );
      return Stack(
        children: [
          for (final (index, place) in places.indexed)
            Positioned.fromRect(
              rect: place,
              child: RawImage(image: _images[index], fit: BoxFit.fill, filterQuality: FilterQuality.medium),
            ),
        ],
      );
    },
  );
}

/// The screen that a disc places its subtitles on, as it lies over the video on [screen].
///
/// Films are often stored without the bars that the disc had above and below. So the video is a part of the frame, in
/// its middle.
Rect filmFrame(PgsCue cue, {required MediaSourceInfo? source, required Size screen, required PictureShape shape}) {
  final frame = Size(cue.width.toDouble(), cue.height.toDouble());
  final video = source?.videoStream;
  final stored = Size((video?.width ?? 0).toDouble(), (video?.height ?? 0).toDouble());
  if (frame.isEmpty || stored.isEmpty) {
    return pictureArea(picture: frame, screen: screen, shape: shape);
  }

  final display = displaySize(stored, aspectRatio: source!.aspectRatio);
  final area = pictureArea(picture: display, screen: screen, shape: shape);
  // With as many points across as the video, those of the frame have the shape of those of the video.
  final part = applyBoxFit(BoxFit.contain, frame.width == stored.width ? stored : display, frame).destination;
  return Rect.fromCenter(
    center: area.center,
    width: area.width * frame.width / part.width,
    height: area.height * frame.height / part.height,
  );
}

/// Where the pictures go, given where the film's [frame] lies on the screen. Those in one half of the frame move out of
/// the way of the edges of what is [free] together, and get smaller when they do not fit.
List<Rect> placeSubtitles(PgsCue cue, {required Rect frame, required Rect free}) {
  final (across, down) = (frame.width / cue.width, frame.height / cue.height);
  final places = [
    for (final picture in cue.pictures)
      Rect.fromLTWH(
        frame.left + picture.left * across,
        frame.top + picture.top * down,
        picture.width * across,
        picture.height * down,
      ),
  ];
  bool isLow(Rect place) => place.center.dy >= frame.center.dy;
  return [
    for (final place in places)
      _fit(
        place,
        group: places.where((other) => isLow(other) == isLow(place)).reduce((a, b) => a.expandToInclude(b)),
        free: free,
      ),
  ];
}

Rect _fit(Rect place, {required Rect group, required Rect free}) {
  final scale = min(1.0, min(free.width / group.width, free.height / group.height));
  final size = group.size * scale;
  final left = group.left.clamp(free.left, max(free.left, free.right - size.width));
  final top = group.top.clamp(free.top, max(free.top, free.bottom - size.height));
  return Rect.fromLTWH(
    left + (place.left - group.left) * scale,
    top + (place.top - group.top) * scale,
    place.width * scale,
    place.height * scale,
  );
}
