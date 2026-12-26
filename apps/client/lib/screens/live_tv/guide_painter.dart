import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/room.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../theme.dart';
import 'live_tv_texts.dart';

/// Which part of the guide is in view: the channel at the top, and the time at the left in milliseconds.
typedef GuideWindow = ({double row, double time});

/// One channel in the grid. Its cells are empty until the channel is known.
class GuideRow {
  const GuideRow({required this.index, required this.channel, required this.cells});

  final int index;
  final BaseItemDto? channel;
  final List<GuideCell> cells;
}

/// Everything that can be painted without asking for more, wherever between [first] and [last] the view is.
class GuideScene {
  const GuideScene({
    required this.rows,
    required this.first,
    required this.last,
    required this.span,
    required this.now,
    required this.settings,
  });

  final List<GuideRow> rows;
  final GuideWindow first;
  final GuideWindow last;

  /// How much time is in view, in milliseconds.
  final int span;
  final DateTime now;
  final GuideSettings settings;

  bool covers(GuideWindow window) =>
      window.row >= first.row && window.row <= last.row && window.time >= first.time && window.time <= last.time;
}

/// Where the view is, also on its way to somewhere.
class GuideViewport extends ChangeNotifier {
  GuideViewport(this._rest) : _at = _rest;

  GuideWindow get at => _at;
  GuideWindow _at;

  /// Where it comes to rest.
  GuideWindow get rest => _rest;
  GuideWindow _rest;

  void show(GuideWindow at, {GuideWindow? rest}) {
    _at = at;
    _rest = rest ?? _rest;
    notifyListeners();
  }
}

/// What the highlight is on, and the time at the left. Without a highlight there is no [cell], nor on the channel itself.
typedef GuideMark = ({int row, bool isOnChannel, GuideCell? cell, DateTime start});

abstract final class GuideMetrics {
  /// At a desk, half an hour is wide enough for a name as long as this one.
  static const _usualName = 'The Evening Report';

  static const rowHeight = 56.0;
  static const headerHeight = 30.0;
  static const gap = 4.0;
  static const _inset = 10.0;

  /// The most that its texts grow with those of the device. Its rows do not, as there would be too few of them. Whoever
  /// needs larger texts has the list of channels.
  static const mostGrowth = 1.1;

  /// What fits in [width], in whole half hours.
  static Duration spanFor(double width, GuideTexts texts) {
    final name = texts._get(_usualName, _Ink.name, double.infinity).width;
    return guideStep * max(1, width ~/ (name + 2 * _inset + gap));
  }
}

/// What goes by the room of the page. All the rest is the same everywhere.
@immutable
class GuideForm {
  const GuideForm._({required this.channelWidth, required this.halfHour, required this.isStacked});

  /// A guide that [isTouched] is pulled along, and has no need of whole half hours.
  factory GuideForm.on(Room room, {required bool isTouched}) => switch (room) {
    Room(isLow: true) => const GuideForm._(channelWidth: _stacked, halfHour: 140, isStacked: true),
    Room(isNarrow: true) => const GuideForm._(channelWidth: _stacked, halfHour: 128, isStacked: true),
    Room(isWide: false) when isTouched => const GuideForm._(channelWidth: _usual, halfHour: 150, isStacked: false),
    _ => const GuideForm._(channelWidth: _usual, halfHour: null, isStacked: false),
  };

  static const _usual = 190.0;
  static const _stacked = 76.0;

  final double channelWidth;

  /// How wide half an hour is. Null where as many whole ones as fit share the room.
  final double? halfHour;

  /// Whether the number of a channel stands below its logo.
  final bool isStacked;
}

enum _Ink { name, over, focused, detail, focusedDetail, badge, focusedBadge, empty, time, day }

final _inks = {
  _Ink.name: TextStyles.label.copyWith(fontSize: 16),
  _Ink.over: TextStyles.label.copyWith(fontSize: 16, color: Palette.textMuted),
  _Ink.focused: TextStyles.label.copyWith(fontSize: 16, color: Palette.onFocus),
  _Ink.detail: TextStyles.small.copyWith(fontSize: 13),
  _Ink.focusedDetail: TextStyles.small.copyWith(fontSize: 13, color: const Color(0xFF3B4454)),
  _Ink.badge: TextStyles.small.copyWith(fontSize: 13, fontWeight: FontWeight.w700, color: Palette.accent),
  _Ink.focusedBadge: TextStyles.small.copyWith(fontSize: 13, fontWeight: FontWeight.w700, color: Palette.onFocus),
  _Ink.empty: TextStyles.small.copyWith(fontSize: 14, color: const Color(0xFF5C6678)),
  _Ink.time: TextStyles.small.copyWith(fontSize: 14),
  _Ink.day: TextStyles.small.copyWith(fontSize: 14, fontWeight: FontWeight.w700, color: Palette.text),
};

/// Texts that were laid out before. Laying out takes far longer than painting.
class GuideTexts {
  GuideTexts(this.around, this.scaler);

  /// Enough for all that is in view, several times over.
  int most = least;
  static const least = 600;

  /// The style of what is around the guide, which has the typeface.
  final TextStyle around;
  final TextScaler scaler;

  final _known = <(String, _Ink, int), TextPainter>{};

  TextPainter _get(String text, _Ink ink, double width) {
    final key = (text, ink, width.isFinite ? width.floor() : -1);
    return _known[key] ??= _lay(text, ink, width);
  }

  TextPainter _lay(String text, _Ink ink, double width) {
    if (_known.length >= most) {
      clear();
    }
    return TextPainter(
      text: TextSpan(text: text, style: around.merge(_inks[ink])),
      textScaler: scaler,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: width);
  }

  void clear() {
    for (final painter in _known.values) {
      painter.dispose();
    }
    _known.clear();
  }
}

/// What a screen reader says of each programme in view, and what someone does with it who hears that.
class GuideVoice {
  const GuideVoice({required this.describe, required this.onPress, required this.onHold});

  final String Function(GuideRow row, GuideCell cell) describe;
  final void Function(int row, DateTime time) onPress;
  final void Function(int row, DateTime time) onHold;
}

typedef _Box = ({GuideRow row, GuideCell cell, Rect place});

/// Programmes as boxes along a time line, one row for each channel. One painter for all of them,
/// because hundreds of widgets that move are too much for a TV.
class GuidePainter extends CustomPainter {
  GuidePainter({required this.scene, required this.view, required this.mark, required this.texts, this.voice})
    : super(repaint: Listenable.merge([view, mark]));

  static const _inset = GuideMetrics._inset;

  /// Narrower than this, a text says nothing.
  static const _leastText = 26.0;
  static const _roomForBadges = 150.0;

  /// The most that [_paintMark] takes.
  static const _roomForMark = 24.0;

  final GuideScene scene;
  final GuideViewport view;
  final ValueListenable<GuideMark> mark;
  final GuideTexts texts;

  /// Null across the room, where the highlight is what is said.
  final GuideVoice? voice;

  static double _x(DateTime time, GuideWindow view, double perMillisecond) =>
      (time.millisecondsSinceEpoch - view.time) * perMillisecond;

  /// Those that are at least partly in [view].
  List<_Box> _boxesIn(GuideWindow view, Size size) {
    final perMillisecond = size.width / scene.span;
    final boxes = <_Box>[];
    for (final row in scene.rows) {
      final top = (row.index - view.row) * GuideMetrics.rowHeight;
      if (top <= -GuideMetrics.rowHeight || top >= size.height) {
        continue;
      }

      for (final cell in row.cells) {
        final place = Rect.fromLTRB(
          _x(cell.start, view, perMillisecond),
          top,
          _x(cell.end, view, perMillisecond) - GuideMetrics.gap,
          top + _boxHeight,
        );
        if (place.right > 0 && place.left < size.width) {
          boxes.add((row: row, cell: cell, place: place));
        }
      }
    }
    return boxes;
  }

  /// For where the view comes to rest. Whoever moves that has to say so, see [RenderObject.markNeedsSemanticsUpdate].
  @override
  SemanticsBuilderCallback? get semanticsBuilder => switch (voice) {
    null => null,
    final voice => (size) => [
      for (final (:row, :cell, :place) in _boxesIn(view.rest, size))
        if (cell.isLoaded)
          CustomPainterSemantics(
            key: ValueKey((row.index, cell.start)),
            rect: place.intersect(Offset.zero & size),
            properties: SemanticsProperties(
              label: voice.describe(row, cell),
              textDirection: TextDirection.ltr,
              button: true,
              onTap: () => voice.onPress(row.index, cell.start),
              onLongPress: () => voice.onHold(row.index, cell.start),
            ),
          ),
    ],
  };

  @override
  void paint(Canvas canvas, Size size) {
    final view = this.view.at;
    final mark = this.mark.value;
    final boxes = _boxesIn(view, size);
    bool isFocused(_Box box) => box.row.index == mark.row && (mark.cell?.contains(box.cell.start) ?? false);

    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    for (final box in boxes) {
      _paintBox(canvas, size, box.place, isFocused(box) ? Palette.focus : _fill(box.cell));
    }
    final now = _x(scene.now, view, size.width / scene.span);
    canvas.drawRect(Rect.fromLTWH(now - 1, 0, 2, size.height), Paint()..color = Palette.accent.withValues(alpha: 0.7));
    for (final box in boxes) {
      _paintTexts(canvas, size, box.cell, box.place, isFocused: isFocused(box));
    }
    canvas.restore();
  }

  static const double _boxHeight = GuideMetrics.rowHeight - GuideMetrics.gap;

  void _paintBox(Canvas canvas, Size size, Rect box, Color? color) {
    if (color == null) {
      return;
    }

    canvas.drawRRect(
      // What goes on past the edge has no corner there.
      RRect.fromRectAndRadius(
        Rect.fromLTRB(max(box.left, -20), box.top, min(box.right, size.width + 20), box.bottom),
        const Radius.circular(6),
      ),
      Paint()..color = color,
    );
  }

  void _paintTexts(Canvas canvas, Size size, GuideCell cell, Rect box, {required bool isFocused}) {
    // Laid out for where the grid comes to rest, so that nothing has to be laid out on the way there.
    final perMillisecond = size.width / scene.span;
    double restingX(DateTime time) => (time.millisecondsSinceEpoch - view.rest.time) * perMillisecond;
    final right = restingX(cell.end) - GuideMetrics.gap;
    final width = right - max(0, restingX(cell.start)) - 2 * _inset;
    final isCut = right < 0 || width < 0;
    final left = max(box.left, 0) + _inset;
    if (isCut || width < _leastText) {
      return;
    }

    // On the way to another time a box is narrower than it will be, and badges can be too much for a small one.
    // The mark of one that goes on past the edge stands at the edge, and can take more than what is in sight.
    // All others fit, and a cut for each of them would cost a TV time.
    final sticksOut = left + max(_roomForBadges, width) > box.right || left + _roomForMark > size.width;
    if (sticksOut) {
      canvas
        ..save()
        ..clipRect(box);
    }
    _paintWords(canvas, size, cell, box, left: left, width: width, isFocused: isFocused);
    if (sticksOut) {
      canvas.restore();
    }
  }

  void _paintWords(
    Canvas canvas,
    Size size,
    GuideCell cell,
    Rect box, {
    required double left,
    required double width,
    required bool isFocused,
  }) {
    final programme = cell.programme;
    if (programme == null) {
      if (cell.isLoaded) {
        final text = texts._get(t('no_guide'), isFocused ? _Ink.focusedDetail : _Ink.empty, width);
        text.paint(canvas, Offset(left, box.center.dy - text.height / 2));
      }
      return;
    }

    var room = width;
    double? edge;
    if (programme.plan != RecordingPlan.none) {
      final right = min(box.right, size.width) - _inset;
      final markWidth = _paintMark(canvas, programme.plan, Offset(right, box.top + 17));
      room -= markWidth;
      edge = box.right > size.width ? right - markWidth : null;
    }
    final isOver = !cell.end.isAfter(scene.now);
    final name = texts._get(
      programme.name,
      isFocused ? _Ink.focused : (isOver ? _Ink.over : _Ink.name),
      max(_leastText, room),
    );
    final badge = badgeOf(programme, scene.settings);
    final hd = programme.isHd && scene.settings.isHdShown.value ? 'HD' : null;
    final episode = episodeOf(programme);
    void paintName(double top) {
      if (edge == null || left + name.width <= edge) {
        return name.paint(canvas, Offset(left, top));
      }

      // It goes on past the edge of the screen, and the mark stands before that.
      canvas
        ..save()
        ..clipRect(Rect.fromLTRB(box.left, box.top, edge, box.bottom));
      name.paint(canvas, Offset(left, top));
      canvas.restore();
    }

    if (badge == null && hd == null && episode == null) {
      return paintName(box.center.dy - name.height / 2);
    }

    paintName(box.top + 7);
    var at = left;
    for (final mark in [?badge, ?hd]) {
      final text = texts._get(mark, isFocused ? _Ink.focusedBadge : _Ink.badge, room);
      text.paint(canvas, Offset(at, box.top + 29));
      at += text.width + 8;
    }
    if (episode != null && room - (at - left) > _leastText) {
      texts
          ._get(episode, isFocused ? _Ink.focusedDetail : _Ink.detail, room - (at - left))
          .paint(canvas, Offset(at, box.top + 29));
    }
  }

  Color? _fill(GuideCell cell) {
    final programme = cell.programme;
    if (programme == null) {
      return cell.isLoaded ? null : Palette.surface.withValues(alpha: 0.5);
    }

    final color = scene.settings.isColored.value ? _colors[programme.kind] : null;
    final isOn = cell.contains(scene.now);
    if (color != null) {
      return Color.alphaBlend(color.withValues(alpha: isOn ? 0.75 : 0.45), Palette.surface);
    }

    return isOn ? Palette.surfaceRaised : Palette.surface;
  }

  static final _colors = {
    ProgrammeKind.kids: Palette.people[1],
    ProgrammeKind.sports: Palette.people[3],
    ProgrammeKind.news: Palette.people[0],
    ProgrammeKind.movie: Palette.people[2],
  };

  /// A dot for one recording, two for a series, and a grey one where the rule leaves this showing out.
  /// Returns the room it takes.
  double _paintMark(Canvas canvas, RecordingPlan plan, Offset right) {
    final paint = Paint()..color = plan == RecordingPlan.skipped ? Palette.textMuted : Palette.recording;
    const radius = 5.0;
    final center = right - const Offset(radius, 0);
    canvas.drawCircle(center, radius, paint);
    if (plan == RecordingPlan.single) {
      return 2 * radius + 6;
    }

    canvas.drawArc(
      Rect.fromCircle(center: center - const Offset(5, 0), radius: radius),
      pi / 2,
      pi,
      false,
      Paint()
        ..color = paint.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    return 2 * radius + 14;
  }

  @override
  bool shouldRepaint(GuidePainter old) => old.scene != scene || old.texts != texts;
}

/// The times above the grid.
class GuideHoursPainter extends CustomPainter {
  GuideHoursPainter({required this.scene, required this.view, required this.texts}) : super(repaint: view);

  final GuideScene scene;
  final GuideViewport view;
  final GuideTexts texts;

  @override
  void paint(Canvas canvas, Size size) {
    final view = this.view.at;
    final span = scene.span;
    final step = guideStep.inMilliseconds;
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    for (var time = view.time ~/ step * step; time < view.time + span; time += step) {
      final x = (time - view.time) * size.width / span;
      final local = DateTime.fromMillisecondsSinceEpoch(time);
      final isMidnight = local.hour == 0 && local.minute == 0;
      final text = isMidnight
          ? texts._get(describeDay(local, today: scene.now), _Ink.day, 240)
          : texts._get(formatTime(local), _Ink.time, 100);
      text.paint(canvas, Offset(x + 2, size.height - text.height - 7));
    }
    final now = (scene.now.millisecondsSinceEpoch - view.time) * size.width / span;
    canvas
      ..drawCircle(Offset(now, size.height - 3), 4, Paint()..color = Palette.accent)
      ..restore();
  }

  @override
  bool shouldRepaint(GuideHoursPainter old) => old.scene != scene || old.texts != texts;
}
