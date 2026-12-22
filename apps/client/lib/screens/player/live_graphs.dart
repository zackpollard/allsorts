import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../theme.dart';

/// How a channel or a running recording comes in: numbers for a glance, and a graph of the last minute beside each.
/// Leaves out what this device or the server never said.
class LiveGraphs extends StatelessWidget {
  const LiveGraphs({super.key, required this.stats, required this.labelWidth});

  final LiveStats stats;
  final double labelWidth;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Observe(
      stats.samples,
      builder: (context, samples) {
        final now = samples.lastOrNull;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Its average takes a moment. The row has its place by then, so that the others need not move.
            if (samples.any((look) => look.incoming != null))
              _buildRow(
                t('info_incoming'),
                _describe(now?.averageIncoming, formatIncoming),
                _trace((look) => look.averageIncoming?.megabits),
              ),
            if (samples.any((look) => look.behindLive != null))
              _buildRow(
                t('info_behind_live'),
                _describe(now?.behindLive, formatWait),
                _trace((look) => look.behindLive?.seconds),
              ),
            if (samples.any((look) => look.buffered != null))
              _buildRow(
                t('info_buffer'),
                _describe(now?.buffered, formatWait),
                _trace((look) => look.buffered?.seconds),
              ),
          ],
        );
      },
    ),
  );

  Widget _buildRow(String label, String value, List<GraphPoint> trace) => Padding(
    key: ValueKey(label),
    padding: const EdgeInsets.only(top: 10),
    child: Row(
      children: [
        SizedBox(
          width: labelWidth,
          child: Text(label, style: TextStyles.small),
        ),
        // In a box of a fixed size, a new number does not move anything, so that nothing outside is painted again.
        SizedBox(
          width: 140,
          height: LiveGraph.height,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(value, style: _numbers),
          ),
        ),
        Expanded(child: LiveGraph(trace: trace)),
      ],
    ),
  );

  static final _numbers = TextStyles.heading.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

  static String _describe<T>(T? value, String Function(T value) format) => value == null ? '–' : format(value);

  List<GraphPoint> _trace(double? Function(LiveSample look) read) {
    final looks = stats.samples.value;
    return [for (final look in looks) (age: looks.last.at.difference(look.at), value: read(look))];
  }
}

extension on int {
  double get megabits => this / 1000000;
}

extension on Duration {
  double get seconds => inMilliseconds / Duration.millisecondsPerSecond;
}

/// Always with one decimal, so that the number does not change its width from one second to the next.
String formatIncoming(int bitsPerSecond) => '${formatNumber(bitsPerSecond.megabits, decimals: 1)} Mbps';

/// `14.2 s`, or `2:05` from a minute on.
String formatWait(Duration wait) =>
    wait < const Duration(minutes: 1) ? '${formatNumber(wait.seconds, decimals: 1)} s' : formatClock(wait);

/// How long before the newest one something was seen, and what. Null where nobody knew.
typedef GraphPoint = ({Duration age, double? value});

/// The last minute of a value, the newest at the right edge, from nothing at the bottom to a round number at the top.
class LiveGraph extends StatefulWidget {
  const LiveGraph({super.key, required this.trace});

  static const height = 34.0;

  final List<GraphPoint> trace;

  @override
  State<LiveGraph> createState() => _LiveGraphState();
}

class _LiveGraphState extends State<LiveGraph> {
  double? _top;

  @override
  Widget build(BuildContext context) {
    final highest = widget.trace.map((point) => point.value).nonNulls.fold(0.0, max);
    final top = _top = findGraphTop(highest, before: _top);
    return CustomPaint(painter: _GraphPainter(widget.trace, top), size: const Size.fromHeight(LiveGraph.height));
  }
}

/// The round number a graph ends at. It gives way at once to a higher value, but goes down again only when there is
/// room to spare: a value that wavers around a round number must not make the graph jump.
double findGraphTop(double highest, {double? before}) {
  final top = _roundUp(highest);
  return before == null || top > before || _roundUp(highest * 1.25) < before ? top : before;
}

double _roundUp(double value) {
  // Less than this is nothing, and must not look like much.
  var step = 1.0;
  while (step * 10 < value) {
    step *= 10;
  }
  return step * const [2, 3, 5, 10].firstWhere((round) => step * round >= value);
}

/// The lines of a graph within [size], one for each stretch without a gap.
List<List<Offset>> traceGraph(List<GraphPoint> trace, {required double top, required Size size}) {
  final lines = <List<Offset>>[];
  Duration? last;
  for (final (:age, :value) in trace) {
    if (value == null) {
      last = null;
      continue;
    }

    // Nobody looked for a while, such as while the overlay was closed.
    if (last == null || last - age > liveStatsGap) {
      lines.add([]);
    }
    last = age;
    lines.last.add(
      Offset(size.width * (1 - age.inMilliseconds / liveStatsWindow.inMilliseconds), size.height * (1 - value / top)),
    );
  }
  return lines;
}

class _GraphPainter extends CustomPainter {
  const _GraphPainter(this.trace, this.top);

  static const _lineWidth = 2.0;
  static final _floor = Paint()..color = Palette.textMuted.withValues(alpha: 0.35);
  static final _area = Paint()..color = Palette.accent.withValues(alpha: 0.3);
  static final _line = Paint()
    ..color = Palette.accent
    ..style = PaintingStyle.stroke
    ..strokeWidth = _lineWidth
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  final List<GraphPoint> trace;
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    // Room for the thickness of the line.
    final inner = Rect.fromLTRB(0, _lineWidth, size.width - _lineWidth, size.height - _lineWidth / 2);
    canvas
      ..drawRect(Rect.fromLTRB(0, size.height - 1, size.width, size.height), _floor)
      ..translate(inner.left, inner.top);
    for (final points in traceGraph(trace, top: top, size: inner.size)) {
      final area = Path()
        ..addPolygon([Offset(points.first.dx, inner.height), ...points, Offset(points.last.dx, inner.height)], true);
      canvas
        ..drawPath(area, _area)
        ..drawPath(Path()..addPolygon(points, false), _line);
    }
  }

  @override
  bool shouldRepaint(_GraphPainter old) => old.trace != trace || old.top != top;
}
