import 'dart:math';

import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'digit_pad.dart';
import 'room.dart';
import 'room_text.dart';
import 'step_page.dart';

/// What gives way to the keys on a small page, and what is left for them.
typedef _Way = ({TextStyle? titleStyle, bool isHelpBelow, double? cameraHeight, double? keysHeight});

/// Asks a device in a hand for some digits, on a page of their own. All of its keys are in sight, whichever way it is held:
/// on a small page the [help] and the size of the [title] give way to them, and to the [camera].
class DigitPage extends StatefulWidget {
  const DigitPage({
    super.key,
    required this.title,
    this.help,
    this.camera,
    required this.digitsHeight,
    required this.builder,
  });

  final String title;
  final String? help;

  /// Stands above the digits, for whoever would rather have them read. It has the height that the keys leave.
  final Widget Function(double height)? camera;

  /// How high the digits are, with their message and what else has to stay in sight.
  final double digitsHeight;

  /// Builds a [DigitInput] with what stands above its digits, and what is left for the keys below them. On a low page there
  /// stands what they are for, because there the keys have a place beside both.
  final Widget Function(List<Widget> above, double? keysHeight) builder;

  @override
  State<DigitPage> createState() => _DigitPageState();
}

class _DigitPageState extends State<DigitPage> {
  static const _widthBeside = 680.0;
  static const _leastCamera = 120.0;

  /// From here on the keys grow first.
  static const _goodCamera = 160.0;
  static const _mostCamera = 300.0;
  static const _gap = 16.0;

  /// What was typed is still there when the device is turned.
  final _input = GlobalKey();

  /// And the camera goes on.
  final _camera = GlobalKey();

  bool get _hasCamera => widget.camera != null;

  /// The first way that leaves the keys of a [page] as much as they need, or the last one. On a low page they stand beside
  /// everything else.
  _Way _arrange(BuildContext context, BoxConstraints page) {
    /// For the keys, and for the camera.
    double heightBelow(TextStyle title, {String? help}) =>
        StepPage.heightBelow(context, page, title: widget.title, style: title, text: help) - widget.digitsHeight;
    if (Room.of(context).isLow) {
      return (
        titleStyle: null,
        // The camera has its place.
        isHelpBelow: _hasCamera || RoomText.isLarge(context),
        cameraHeight: _hasCamera ? _limit(heightBelow(TextStyles.title)) : null,
        keysHeight: null,
      );
    }

    final least = DigitPad.leastHeight + (_hasCamera ? _leastCamera + _gap : 0);
    _Way share(double height, TextStyle style, {required bool isHelpBelow}) {
      final cameraHeight = _hasCamera
          ? _limit(max(min(height - _gap - DigitPad.leastHeight, _goodCamera), height - _gap - DigitPad.bestHeight))
          : null;
      return (
        titleStyle: style,
        isHelpBelow: isHelpBelow,
        cameraHeight: cameraHeight,
        keysHeight: cameraHeight == null ? height : height - _gap - cameraHeight,
      );
    }

    final height = heightBelow(TextStyles.display, help: widget.help);
    if (height >= least) {
      return share(height, TextStyles.display, isHelpBelow: false);
    }

    final style = [
      TextStyles.display,
      TextStyles.title,
    ].firstWhere((style) => heightBelow(style) >= least, orElse: () => TextStyles.heading);
    return share(heightBelow(style), style, isHelpBelow: true);
  }

  static double _limit(double height) => height.clamp(_leastCamera, _mostCamera);

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, page) => _build(context, _arrange(context, page)));

  Widget _build(BuildContext context, _Way way) {
    final (:titleStyle, :isHelpBelow, :cameraHeight, :keysHeight) = way;
    final isLow = Room.of(context).isLow;
    final help = switch (widget.help) {
      final String help => Text(help, style: TextStyles.body.copyWith(color: Palette.textMuted)),
      null => null,
    };
    final above = [
      if (isLow) ...[
        Semantics(header: true, child: Text(widget.title, style: TextStyles.title)),
        if (!isHelpBelow) ?help,
        const SizedBox(height: _gap),
      ],
      if (cameraHeight != null) ...[
        KeyedSubtree(key: _camera, child: widget.camera!(cameraHeight)),
        const SizedBox(height: _gap),
      ],
    ];
    return StepPage(
      title: isLow ? null : widget.title,
      titleStyle: titleStyle,
      belowTitle: isLow || isHelpBelow ? null : help,
      width: isLow ? _widthBeside : StepPage.usualWidth,
      isInMiddle: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 24,
        children: [
          KeyedSubtree(key: _input, child: widget.builder(above, keysHeight)),
          if (isHelpBelow) ?help,
        ],
      ),
    );
  }
}
