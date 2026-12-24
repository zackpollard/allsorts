import 'dart:async';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/artwork_image.dart';
import '../../scope.dart';
import '../../theme.dart';

/// The picture at one moment of the video, cut from a sheet of them.
class SeekPreviewImage extends StatefulWidget {
  const SeekPreviewImage({
    super.key,
    required this.previews,
    required this.position,
    this.rest = Duration.zero,
    this.width = usualWidth,
  });

  static const usualWidth = 256.0;

  final SeekPreviews previews;
  final Duration position;

  /// How long to wait for another sheet. A mouse can pass all of them at once, and only the last one matters.
  final Duration rest;
  final double width;

  @override
  State<SeekPreviewImage> createState() => _SeekPreviewImageState();
}

class _SeekPreviewImageState extends State<SeekPreviewImage> {
  late final _listener = ImageStreamListener(_onImage, onError: _onError);
  ImageStream? _stream;
  Timer? _rest;

  /// Which sheet is wanted. It may still be on its way.
  int? _number;
  int? _aheadNumber;
  int _direction = 1;

  /// What is on screen. While a sheet is on its way that is the last picture of the one before.
  ({ImageInfo sheet, SeekPreview preview})? _shown;
  late Logger _logger;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _logger = ServicesScope.of(context).logger;
    _follow();
  }

  @override
  void didUpdateWidget(SeekPreviewImage old) {
    super.didUpdateWidget(old);
    if (old.previews != widget.previews) {
      _number = _aheadNumber = null;
    }
    if (old.position != widget.position) {
      _direction = widget.position > old.position ? 1 : -1;
    }
    _follow();
  }

  @override
  void dispose() {
    _rest?.cancel();
    _stream?.removeListener(_listener);
    _shown?.sheet.dispose();
    super.dispose();
  }

  void _follow() {
    final preview = widget.previews.at(widget.position);
    if (preview.sheet == _number) {
      final shown = _shown;
      if (shown != null && shown.preview.sheet == _number) {
        _shown = (sheet: shown.sheet, preview: preview);
        _fetchAhead();
      }
      return;
    }

    _stream?.removeListener(_listener);
    _stream = null;
    _rest?.cancel();
    _number = preview.sheet;
    // A sheet that is still in memory arrives at once, and then nothing else says that there is something new.
    widget.rest == Duration.zero ? _fetch() : _rest = Timer(widget.rest, () => setState(_fetch));
  }

  void _fetch() =>
      _stream = _pictureOf(_number!).resolve(createLocalImageConfiguration(context))..addListener(_listener);

  /// The next sheet, for someone who keeps going the same way. Not before half of this one is behind them, because
  /// each takes a lot of memory.
  void _fetchAhead() {
    final ahead = widget.previews.at(widget.position + widget.previews.sheetLength * 0.5 * _direction).sheet;
    if (ahead != _number && ahead != _aheadNumber) {
      _aheadNumber = ahead;
      unawaited(precacheImage(_pictureOf(ahead), context, onError: _logFailure));
    }
  }

  ImageProvider _pictureOf(int sheet) {
    final uri = widget.previews.sheetUri(SessionScope.of(context).client, sheet);
    // A sheet holds a hundred pictures, so decoding more pixels than are shown is a waste of memory.
    final pixels = (widget.width * MediaQuery.devicePixelRatioOf(context)).round();
    final picture = pictureAt(context, uri, isKept: false);
    return widget.previews.width > pixels ? ResizeImage(picture, width: pixels * widget.previews.columns) : picture;
  }

  void _onImage(ImageInfo sheet, bool isSynchronous) {
    void receive() {
      _shown?.sheet.dispose();
      _shown = (sheet: sheet, preview: widget.previews.at(widget.position));
    }

    // One from the cache arrives while the widget is being built.
    isSynchronous ? receive() : setState(receive);
    _fetchAhead();
  }

  /// Rather no picture than one of another place.
  void _onError(Object error, StackTrace? stack) {
    _logFailure(error, stack);
    setState(() {
      _shown?.sheet.dispose();
      _shown = null;
    });
  }

  void _logFailure(Object error, StackTrace? stack) => _logger.debug('No preview for this place: $error');

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    height: widget.width / widget.previews.aspectRatio,
    child: switch (_shown) {
      null => const ColoredBox(color: Palette.surface),
      (:final sheet, :final preview) => CustomPaint(painter: _CutPainter(sheet.image, widget.previews, preview)),
    },
  );
}

class _CutPainter extends CustomPainter {
  const _CutPainter(this.sheet, this.previews, this.preview);

  final ui.Image sheet;
  final SeekPreviews previews;
  final SeekPreview preview;

  @override
  void paint(Canvas canvas, Size size) {
    // The last sheet can be shorter than the others, but never narrower.
    final width = sheet.width / previews.columns;
    final height = width / previews.aspectRatio;
    canvas.drawImageRect(
      sheet,
      Offset(preview.column * width, preview.row * height) & Size(width, height),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CutPainter old) => old.sheet != sheet || old.preview != preview;
}
