import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../scope.dart';
import '../../theme.dart';

/// The picture at one moment of the video, cut from a sheet of them.
class SeekPreviewImage extends StatefulWidget {
  const SeekPreviewImage({super.key, required this.previews, required this.position});

  static const width = 256.0;

  final SeekPreviews previews;
  final Duration position;

  @override
  State<SeekPreviewImage> createState() => _SeekPreviewImageState();
}

class _SeekPreviewImageState extends State<SeekPreviewImage> {
  late final _listener = ImageStreamListener(_onImage, onError: _onError);
  ImageStream? _stream;
  ImageInfo? _sheet;
  int? _sheetNumber;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(SeekPreviewImage old) {
    super.didUpdateWidget(old);
    if (old.previews != widget.previews) {
      _sheetNumber = null;
    }
    _follow();
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _sheet?.dispose();
    super.dispose();
  }

  void _follow() {
    final number = widget.previews.at(widget.position).sheet;
    if (number == _sheetNumber) {
      return;
    }

    _stream?.removeListener(_listener);
    _sheet?.dispose();
    _sheet = null;
    _sheetNumber = number;
    final uri = widget.previews.sheetUri(SessionScope.of(context).client, number);
    // A sheet holds a hundred pictures, so decoding more pixels than are shown is a waste of memory.
    final pixels = (SeekPreviewImage.width * MediaQuery.devicePixelRatioOf(context)).round();
    final provider = widget.previews.width > pixels
        ? ResizeImage(NetworkImage('$uri'), width: pixels * widget.previews.columns)
        : NetworkImage('$uri');
    _stream = (provider as ImageProvider<Object>).resolve(createLocalImageConfiguration(context))
      ..addListener(_listener);
  }

  void _onImage(ImageInfo sheet, bool isSynchronous) {
    void receive() {
      _sheet?.dispose();
      _sheet = sheet;
    }

    // One from the cache arrives while the widget is being built.
    isSynchronous ? receive() : setState(receive);
  }

  void _onError(Object error, StackTrace? stack) =>
      ServicesScope.of(context).logger.debug('No preview for this place: $error');

  @override
  Widget build(BuildContext context) => SizedBox(
    width: SeekPreviewImage.width,
    height: SeekPreviewImage.width / widget.previews.aspectRatio,
    child: _sheet == null
        ? const ColoredBox(color: Palette.surface)
        : CustomPaint(painter: _CutPainter(_sheet!.image, widget.previews, widget.previews.at(widget.position))),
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
