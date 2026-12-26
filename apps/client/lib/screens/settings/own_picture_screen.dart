import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/dialog.dart';
import '../../components/edges.dart';
import '../../components/load_view.dart';
import '../../components/message_panel.dart';
import '../../components/page_change.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/spinner.dart';
import '../../components/step_page.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../../theme.dart';

/// Has someone choose a picture of themselves, and the part of it that everybody is to see.
Future<void> chooseOwnPicture(BuildContext context, PictureChooser chooser) async {
  if (await _choose(context, chooser) case final Uint8List file when context.mounted) {
    await Navigator.of(context).push(
      // Everything that moves on it moves the picture.
      screenRoute<void>(
        OwnPictureScreen(chooser: chooser, file: file),
        hasPerson: false,
        hasStrip: false,
        way: PageWay.none,
      ),
    );
  }
}

/// Null when there is none, after saying why unless that is what they wanted.
Future<Uint8List?> _choose(BuildContext context, PictureChooser chooser) async {
  final Services(:accounts, :logger) = ServicesScope.of(context);
  // Whoever looks through their photos for a while is still the same person.
  if (chooser.hidesApp) {
    accounts.sendAway();
  }
  try {
    return await chooser.choose();
  } on PictureFailure catch (failure, stack) {
    accounts.keepHere();
    logger.error('No picture was chosen', failure, stack);
    if (context.mounted) {
      await tell(context, title: t('picture_none'));
    }
    return null;
  }
}

/// A picture that can be moved about and made larger behind a round hole, which is what everybody sees of it.
class OwnPictureScreen extends StatefulWidget {
  const OwnPictureScreen({super.key, required this.chooser, required this.file});

  final PictureChooser chooser;

  /// As it came from the device: a photo that can be large, turned by a note in it, and of many formats.
  final Uint8List file;

  @override
  State<OwnPictureScreen> createState() => _OwnPictureScreenState();
}

class _OwnPictureScreenState extends State<OwnPictureScreen> {
  /// So many pixels are enough for the hole at its largest, and for what is sent when someone makes the picture larger.
  static const _shortest = 1600.0;

  /// For one that is very long, such as a panorama.
  static const _longest = 6000.0;
  static const _mostZoom = 6.0;

  ui.Image? _picture;
  bool _isUnreadable = false;
  int _attempt = 0;

  /// The part of the picture behind the hole, in its pixels.
  Rect _part = Rect.zero;

  /// The way from the picture as it lies behind a hole of this size to where it was moved.
  ({double side, TransformationController place})? _hole;

  @override
  void initState() {
    super.initState();
    unawaited(_open(widget.file));
  }

  @override
  void dispose() {
    _picture?.dispose();
    _hole?.place.dispose();
    super.dispose();
  }

  Future<void> _open(Uint8List file) async {
    final attempt = ++_attempt;
    final logger = ServicesScope.of(context).logger;
    ui.Image? picture;
    try {
      picture = await _read(file);
    } on Exception catch (error, stack) {
      logger.error('The picture could not be read', error, stack);
    }
    if (!mounted || attempt != _attempt) {
      return picture?.dispose();
    }

    _dropHole();
    setState(() {
      _picture?.dispose();
      _picture = picture;
      _isUnreadable = picture == null;
      if (picture != null) {
        final size = Size(picture.width.toDouble(), picture.height.toDouble());
        _part = Rect.fromCircle(center: size.center(Offset.zero), radius: size.shortestSide / 2);
      }
    });
  }

  /// Never larger than it is needed: a photo of today would fill the memory of a small phone.
  static Future<ui.Image> _read(Uint8List file) async {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(file),
      getTargetSize: (width, height) {
        final scale = min(1, min(_shortest / min(width, height), _longest / max(width, height)));
        return ui.TargetImageSize(width: (width * scale).round(), height: (height * scale).round());
      },
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  void _dropHole() {
    final old = _hole;
    _hole = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.place.dispose());
  }

  /// How large the picture is where its shorter side just fills the hole.
  Size _sizeIn(double side) {
    final picture = _picture!;
    return Size(picture.width.toDouble(), picture.height.toDouble()) * (side / min(picture.width, picture.height));
  }

  /// With another size of the hole the same part of the picture is behind it.
  TransformationController _placeIn(double side) {
    if (_hole case (side: final known, :final place) when known == side) {
      return place;
    }

    _dropHole();
    final zoom = min(_picture!.width, _picture!.height) / _part.width;
    final perPixel = side / _part.width;
    final place = TransformationController(
      Matrix4.translationValues(-_part.left * perPixel, -_part.top * perPixel, 0)..scaleByDouble(zoom, zoom, 1, 1),
    );
    place.addListener(() => _follow(place, side));
    _hole = (side: side, place: place);
    return place;
  }

  void _follow(TransformationController place, double side) {
    final perPixel = _sizeIn(side).width / _picture!.width;
    final corners = Rect.fromPoints(place.toScene(Offset.zero), place.toScene(Offset(side, side)));
    _part = Rect.fromLTWH(
      corners.left / perPixel,
      corners.top / perPixel,
      corners.width / perPixel,
      corners.height / perPixel,
    );
  }

  Future<void> _chooseOther() async {
    if (await _choose(context, widget.chooser) case final Uint8List file when mounted) {
      await _open(file);
    }
  }

  Future<void> _use() async {
    final Session(:own, :profile) = SessionScope.of(context);
    final navigator = Navigator.of(context);
    final logger = ServicesScope.of(context).logger;
    Future<void> send() async {
      await own.setPicture(await widget.chooser.pack(await _cutOut(), side: ownPictureSide));
      await profile.reload();
    }

    try {
      await holdWhile(context, send());
    } on Exception catch (error, stack) {
      logger.error('The picture was not sent', error, stack);
      if (mounted) {
        await tell(context, title: describeError(error));
      }
      return;
    }
    if (mounted) {
      navigator.pop();
    }
  }

  /// Four bytes for each pixel of the part behind the hole.
  Future<Uint8List> _cutOut() async {
    const whole = Rect.fromLTWH(0, 0, ownPictureSide + 0.0, ownPictureSide + 0.0);
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      // What is see-through has no colour of its own.
      ..drawRect(whole, Paint()..color = Palette.surfaceRaised)
      ..drawImageRect(_picture!, _part, whole, Paint()..filterQuality = FilterQuality.medium);
    final drawing = recorder.endRecording();
    final cut = await drawing.toImage(ownPictureSide, ownPictureSide);
    drawing.dispose();
    try {
      return (await cut.toByteData())!.buffer.asUint8List();
    } finally {
      cut.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    final margins = Room.marginsOf(
      context,
    ).copyWith(top: room.titleTop, bottom: WithinEdges.lowerOf(context) + (room.isLow ? 12 : 20));
    final buttons = ButtonRow(
      kind: RowKind.steps,
      isAutofocused: true,
      actions: [
        if (_picture != null) RowAction(label: t('picture_use'), isMain: true, onSelect: () => unawaited(_use())),
        RowAction(
          label: t('picture_choose_other'),
          isQuiet: _picture != null,
          isMain: _picture == null,
          onSelect: () => unawaited(_chooseOther()),
        ),
      ],
    );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Semantics(header: true, child: Text(t('picture_own'), style: TextStyles.title)),
        if (!RoomText.isLarge(context))
          Text(t('picture_hint'), style: TextStyles.body.copyWith(color: Palette.textMuted)),
      ],
    );
    return ColoredBox(
      color: Palette.background,
      child: Padding(
        padding: margins,
        child: room.isLow
            ? Row(
                spacing: 32,
                children: [
                  Expanded(child: _buildPicture()),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 20,
                      children: [
                        Flexible(child: words),
                        buttons,
                      ],
                    ),
                  ),
                ],
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: StepPage.usualWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 24,
                    children: [
                      words,
                      Expanded(child: _buildPicture()),
                      buttons,
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildPicture() => switch (_picture) {
    _ when _isUnreadable => MessagePanel(icon: AppIcons.error, message: t('picture_unreadable')),
    null => const Center(child: Spinner()),
    final ui.Image picture => LayoutBuilder(
      builder: (context, space) {
        final side = space.biggest.shortestSide.floorToDouble();
        final size = _sizeIn(side);
        return Center(
          child: Semantics(
            image: true,
            label: t('picture_own'),
            child: SizedBox.square(
              dimension: side,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Sizes.radius),
                child: CustomPaint(
                  foregroundPainter: const _HolePainter(),
                  child: InteractiveViewer(
                    key: ValueKey((picture, side)),
                    transformationController: _placeIn(side),
                    constrained: false,
                    minScale: 1,
                    maxScale: _mostZoom,
                    child: SizedBox.fromSize(
                      size: size,
                      child: RawImage(image: picture, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  };
}

/// Dims what nobody will see.
class _HolePainter extends CustomPainter {
  const _HolePainter();

  static const _line = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(all)
          ..addOval(all),
        Paint()..color = Palette.scrim,
      )
      ..drawOval(
        all.deflate(_line / 2),
        Paint()
          ..color = Palette.text
          ..style = PaintingStyle.stroke
          ..strokeWidth = _line,
      );
  }

  @override
  bool shouldRepaint(_HolePainter old) => false;
}
