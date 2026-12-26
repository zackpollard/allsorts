import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import 'motion.dart';

/// One line of text that ends in dots when it does not fit, and runs past instead while the remote is on it.
class TextLine extends StatelessWidget {
  const TextLine(this.text, {super.key, required this.style, required this.isFocused});

  final String text;
  final TextStyle style;
  final bool isFocused;

  @override
  Widget build(BuildContext context) => isFocused
      ? RunningText(text, style: style)
      : Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
}

/// One line of text for what the remote is on. When it does not fit, it runs past to its end and goes back, once, as
/// soon as someone has rested there. Everything else has an ordinary [Text], which costs nothing.
class RunningText extends StatefulWidget {
  const RunningText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<RunningText> createState() => _RunningTextState();
}

class _RunningTextState extends State<RunningText> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this)..addStatusListener(_onStatus);
  Timer? _start;

  /// The whole text, while it runs.
  TextPainter? _whole;
  late Animation<double> _place;

  @override
  void initState() {
    super.initState();
    _start = Timer(runDelay, _run);
  }

  @override
  void didUpdateWidget(RunningText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _controller.stop();
      _stop();
      _start?.cancel();
      _start = Timer(runDelay, _run);
    }
  }

  @override
  void dispose() {
    _start?.cancel();
    _whole?.dispose();
    _controller.dispose();
    super.dispose();
  }

  /// Some screen readers ask for semantics and nothing else.
  bool get _canMove =>
      !MediaQuery.disableAnimationsOf(context) &&
      !wantsLessMotion(context) &&
      !MediaQuery.accessibleNavigationOf(context) &&
      !View.of(context).platformDispatcher.semanticsEnabled;

  void _run() {
    final line = context.findRenderObject();
    if (line is! RenderParagraph || !line.didExceedMaxLines || !_canMove) {
      return;
    }

    final whole = TextPainter(
      text: line.text,
      textDirection: line.textDirection,
      textScaler: line.textScaler,
      locale: line.locale,
    )..layout();
    final (:from, :to) = pathOf(whole, line.size.width);
    if (from == to) {
      return whole.dispose();
    }

    final there = Duration(microseconds: (to - from).abs() * Duration.microsecondsPerSecond ~/ runSpeed);
    _controller.duration = there + runPause + runReturn;
    _place = TweenSequence([
      TweenSequenceItem(
        tween: Tween(begin: from, end: to),
        weight: there.inMicroseconds.toDouble(),
      ),
      TweenSequenceItem(tween: ConstantTween(to), weight: runPause.inMicroseconds.toDouble()),
      TweenSequenceItem(
        tween: Tween(begin: to, end: from).chain(CurveTween(curve: Curves.easeInOut)),
        weight: runReturn.inMicroseconds.toDouble(),
      ),
    ]).animate(_controller);
    setState(() => _whole = whole);
    unawaited(_controller.forward(from: 0));
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      setState(_stop);
    }
  }

  void _stop() {
    _whole?.dispose();
    _whole = null;
  }

  @override
  Widget build(BuildContext context) => switch (_whole) {
    final TextPainter whole => RepaintBoundary(
      child: CustomPaint(size: Size(double.infinity, whole.height), painter: _RunPainter(whole, _place)),
    ),
    null => Text(widget.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: widget.style),
  };
}

/// Where a line that is wider than its place starts and ends when it runs past. A name in Arabic starts at the right,
/// whatever the language of the app.
({double from, double to}) pathOf(TextPainter line, double width) {
  final beyond = line.width - width;
  if (beyond <= 0) {
    return (from: 0, to: 0);
  }

  final first = line.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1)).firstOrNull;
  final startsRight = first == null ? line.textDirection == TextDirection.rtl : first.left > line.width / 2;
  return startsRight ? (from: -beyond, to: 0) : (from: 0, to: -beyond);
}

class _RunPainter extends CustomPainter {
  const _RunPainter(this.whole, this.place) : super(repaint: place);

  final TextPainter whole;
  final Animation<double> place;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    whole.paint(canvas, Offset(place.value, 0));
  }

  @override
  bool shouldRepaint(_RunPainter old) => old.whole != whole;
}
