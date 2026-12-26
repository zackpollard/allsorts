import 'dart:math';

import 'font_face.dart';
import 'styled_file.dart';
import 'styled_layout.dart';
import 'styled_line.dart';
import 'styled_shape.dart';

/// A line as it is to be drawn at one moment.
class StyledSprite {
  StyledSprite._(
    this.line,
    this.look,
    this.block, {
    required this.phase,
    required this.lasting,
    required this.place,
    required this.center,
    required ({int from, int to}) stays,
  }) : _stays = stays;

  final StyledLine line;
  final StyledLook look;
  final StyledBlock block;

  /// Where on the canvas the block begins.
  final StyledPlace place;

  /// What turned letters turn around.
  final StyledPlace center;

  /// Two sprites of a line with the same phase differ at most in where they are and how much of them can be seen.
  final int phase;

  /// From when to when it looks just like this.
  final ({int from, int to}) _stays;

  /// For how many milliseconds it looks the same from now on, apart from its place and its fading.
  final int lasting;

  /// How much of it is drawn. It gets no more again while the device does not keep up, or it would flicker. See
  /// [StyledStage.shareWork].
  StyledDetail detail = StyledDetail.full;

  /// How far it has moved down, or up when below 0, to make room for others.
  double shift = 0;

  /// Whether it has found its place, which it then keeps for as long as it is there.
  bool _isSettled = false;

  /// Whether it may move away from what covers it. Signs belong where they are.
  bool get isMovable => !line.isPlaced;

  bool get isLow => look.alignment <= 3;

  /// How long it takes to draw, compared to a piece of text without an edge.
  double _measureWork(StyledDetail detail) {
    var work = switch (look.stencil) {
      null => 0.0,
      (:final commands, scale: _, lift: _) => 2 + commands.length / _commandsLikeText,
    };
    for (final StyledSegment(:pen, :shape, :letters) in block.segments) {
      final isShape = letters == null;
      if (isShape && detail == StyledDetail.words) {
        continue;
      }

      final once = isShape ? 1 + shape.steps.length / _stepsLikeText : 1.0;
      final hasShadow = detail.index < StyledDetail.plain.index && (pen.shadowX != 0 || pen.shadowY != 0);
      final hasEdge = (pen.edgeX > 0 || pen.edgeY > 0) && !(isShape && detail == StyledDetail.plain);
      final isSoft = detail == StyledDetail.full && (pen.blur > 0 || pen.softness > 0);
      work += once * (1 + (hasShadow ? 2 : 0) + (hasEdge ? 2 : 0)) + (isSoft ? _glowLikeText : 0);
    }
    return work;
  }

  static const _stepsLikeText = 20;
  static const _commandsLikeText = 160;
  static const _glowLikeText = 10;

  /// All it covers together with its edges.
  StyledBox get box => (
    left: place.x + block.left - block.edge.side,
    top: place.y + block.top - block.edge.top + shift,
    right: place.x + block.right + block.edge.side,
    bottom: place.y + block.bottom + block.edge.bottom + shift,
  );
}

/// How much of what a file asks for is drawn. A TV that falls behind stops the video, so when too much comes together
/// what is missed the least goes first.
enum StyledDetail {
  full,

  /// Edges are sharp.
  noGlow,

  /// Without shadows and edges around shapes as well.
  plain,

  /// Only what can be read.
  words,
}

/// Knows which lines are on screen at any moment, and where.
class StyledStage {
  StyledStage(this.file, {required FontBook fonts, required MeasureLetters measure, ({int width, int height})? video})
    : canvas = StyledCanvas(file, video: video) {
    _setter = StyledSetter(canvas, fonts: fonts, measure: measure);
  }

  final StyledFile file;
  final StyledCanvas canvas;
  late final StyledSetter _setter;

  /// All that are there at the moment, and those of them that are drawn, in that order.
  var _present = <StyledEvent>[];
  var _lines = <StyledLine>[];
  final _sprites = <StyledLine, StyledSprite>{};
  int _moment = 0;

  /// All events before this one have come already.
  int _next = 0;
  int _shuffles = 0;

  /// How much may be drawn at once, counted in pieces of text without an edge. See [easeOff].
  int _mostWork = _usualWork;
  static const _usualWork = 600;
  static const _leastWork = 60;

  /// What had to be drawn for the last picture and has to be for the next one, as it moves. See [shareWork].
  List<StyledSprite> _always = const [];

  /// How much more of what is drawn only once may come together. It delays a single picture and none of those after it.
  static const _onceMore = 8;

  /// Lines beyond this are left out. Those that are gone after a few pictures count for more than one, since others have
  /// to be set and drawn in their place all the time.
  static const _mostLines = 1000;
  static const _shortLife = 200;
  static const _shortWeight = 4;

  /// Shapes that cut lines are of the same kind as those that are drawn.
  StyledShape readShape(String commands) => _setter.readShape(commands);

  /// Draws less from now on, as the device does not keep up. Returns whether that leaves out anything that is there.
  bool easeOff() {
    double measure() => _always.fold(0, (sum, sprite) => sum + sprite._measureWork(sprite.detail));
    final before = measure();
    _mostWork = max(_leastWork, _mostWork ~/ 2);
    _reduceTo(_mostWork, _always);
    return measure() < before;
  }

  /// Draws as much as at first again.
  void recover() {
    if (_mostWork == _usualWork) {
      return;
    }

    _mostWork = _usualWork;
    for (final sprite in _sprites.values) {
      sprite.detail = StyledDetail.full;
    }
  }

  /// Forgets how wide letters are, as fonts have come since.
  void setAgain() => _sprites.clear();

  /// Everything on screen at a moment, in milliseconds. What is at the back comes first.
  List<StyledSprite> at(int moment) {
    _follow(moment);
    final sprites = <StyledSprite>[];
    for (final line in _lines) {
      if (_setLine(line, moment) case final StyledSprite sprite) {
        sprites.add(sprite);
      }
    }
    _makeRoom(sprites);
    return sprites;
  }

  /// Decides how much is drawn of lines that have to be drawn now: [once], as they are kept as pictures afterwards, or
  /// [always], each time that something moves. All others are such pictures already, which cost next to nothing.
  void shareWork({List<StyledSprite> once = const [], List<StyledSprite> always = const []}) {
    _always = always;
    _reduceTo(_mostWork * _onceMore, once);
    _reduceTo(_mostWork, always);
  }

  static void _reduceTo(int most, List<StyledSprite> sprites) {
    final detail = StyledDetail.values.firstWhere(
      (detail) => sprites.fold(0.0, (sum, sprite) => sum + sprite._measureWork(detail)) <= most,
      orElse: () => StyledDetail.words,
    );
    for (final sprite in sprites) {
      if (detail.index > sprite.detail.index) {
        sprite.detail = detail;
      }
    }
  }

  /// Whether the picture is a different one with every moment that passes.
  bool isMovingAt(int moment) {
    _follow(moment);
    return _lines.any((line) => line.isMovingAt(moment));
  }

  /// When there is something else to see. Null when nothing follows.
  int? changeAfter(int moment) {
    _follow(moment);
    int? next = _next < file.events.length ? file.events[_next].start : null;
    for (final line in _lines) {
      final change = line.changeAfter(moment) ?? line.event.end;
      next = next == null ? change : min(next, change);
    }
    return next;
  }

  void _follow(int moment) {
    if (moment < _moment || _shuffles != file.shuffles) {
      _next = 0;
      _present = [];
    }
    _shuffles = file.shuffles;
    _moment = moment;
    final events = file.events;
    final come = <StyledEvent>[];
    while (_next < events.length && events[_next].start <= moment) {
      if (events[_next].end > moment) {
        come.add(events[_next]);
      }
      _next++;
    }
    final stayed = [
      for (final event in _present)
        if (event.end > moment) event,
    ];
    if (come.isEmpty && stayed.length == _present.length) {
      return;
    }

    _present = [...stayed, ...come];
    final known = {for (final line in _lines) line.event: line};
    _lines = [for (final event in _choose(_present)) known[event] ?? StyledLine(event, file)];
    final kept = _lines.toSet();
    _sprites.removeWhere((line, _) => !kept.contains(line));
  }

  /// Of too many, lines to be read count more than signs, and what is in front more than what is behind it.
  static List<StyledEvent> _choose(List<StyledEvent> events) {
    final chosen = [...events];
    if (chosen.length * _shortWeight > _mostLines) {
      chosen.sort((a, b) => a.isPlaced == b.isPlaced ? _compare(b, a) : (a.isPlaced ? 1 : -1));
      var room = _mostLines;
      final end = chosen.indexWhere((event) => (room -= _weigh(event)) < 0);
      chosen.length = end < 0 ? chosen.length : end;
    }
    return chosen..sort(_compare);
  }

  static int _weigh(StyledEvent event) => event.end - event.start < _shortLife ? _shortWeight : 1;

  static int _compare(StyledEvent a, StyledEvent b) =>
      a.layer != b.layer ? a.layer.compareTo(b.layer) : a.order.compareTo(b.order);

  StyledSprite? _setLine(StyledLine line, int moment) {
    final last = _sprites[line];
    if (last != null && moment >= last._stays.from && moment < last._stays.to) {
      return last;
    }

    final look = line.lookAt(moment);
    final phase = line.phaseAt(moment);
    final event = line.event;
    final style = file.styleOf(event);
    int choose(int own, int usual) => own == 0 ? usual : own;
    final left = choose(event.marginLeft, style.marginLeft) * canvas.across;
    final right = choose(event.marginRight, style.marginRight) * canvas.across;
    final isSame = last != null && last.phase == phase && !line.isChangingAt(moment);
    final block = isSame ? last.block : _setter.set(look, room: canvas.width - left - right);
    if (block == null) {
      return null;
    }

    final margin = choose(event.marginVertical, style.marginVertical).toDouble();
    final place = _place(look, block, left: left, margin: margin);
    final sprite = StyledSprite._(
      line,
      look,
      block,
      phase: phase,
      lasting: line.isChangingAt(moment) ? 0 : (line.lookChangeAfter(moment) ?? event.end) - moment,
      stays: (from: moment, to: line.isMovingAt(moment) ? moment + 1 : line.changeAfter(moment) ?? event.end),
      place: place,
      center: _findCenter(look, block, place),
    );
    if (last != null) {
      sprite.detail = last.detail;
    }
    if (last != null && last.block.height == block.height) {
      sprite
        ..shift = last.shift
        .._isSettled = last._isSettled;
    }
    return _sprites[line] = sprite;
  }

  StyledPlace _place(StyledLook look, StyledBlock block, {required double left, required double margin}) {
    final base = block.findBase(look.alignment);
    final (:x, :y) = switch (look.place) {
      final StyledPlace place => (x: place.x * canvas.across - base.x, y: place.y - base.y),
      null => (
        x: left,
        y: switch (look.alignment) {
          >= 7 => margin - block.top,
          >= 4 => (canvas.height - block.top - block.bottom) / 2,
          _ => canvas.height - margin - block.bottom,
        },
      ),
    };
    return switch (look.scroll) {
      null => (x: x, y: y),
      (direction: StyledScrolling.left, :final shift, top: _, bottom: _) => (
        x: (file.width - shift) * canvas.across - block.left,
        y: y,
      ),
      (direction: StyledScrolling.right, :final shift, top: _, bottom: _) => (
        x: shift * canvas.across - block.right,
        y: y,
      ),
      (direction: StyledScrolling.up, :final shift, top: _, :final bottom) => (x: x, y: bottom - shift - block.top),
      (direction: StyledScrolling.down, :final shift, :final top, bottom: _) => (x: x, y: top + shift - block.bottom),
    };
  }

  StyledPlace _findCenter(StyledLook look, StyledBlock block, StyledPlace place) {
    if (look.origin case (:final x, :final y)) {
      return (x: x * canvas.across, y: y);
    }

    final base = block.findBase(look.alignment);
    return (x: place.x + base.x, y: place.y + base.y);
  }

  /// Lines that come while others are there move to where nothing is in the way.
  static void _makeRoom(List<StyledSprite> sprites) {
    final taken = <int, List<StyledBox>>{};
    final yielding = [
      for (final sprite in sprites)
        if (sprite.line.isYielding && sprite.block.width > 0 && sprite.block.height > 0) sprite,
    ];
    for (final sprite in yielding) {
      final boxes = taken[sprite.line.event.layer] ??= [];
      sprite._isSettled = sprite._isSettled && !boxes.any((box) => _isInWay(box, sprite.box));
      if (sprite._isSettled) {
        boxes.add(sprite.box);
      }
    }
    for (final sprite in yielding.where((sprite) => !sprite._isSettled)) {
      final boxes = taken[sprite.line.event.layer]!..sort((a, b) => a.top.compareTo(b.top));
      sprite
        ..shift = 0
        .._isSettled = true;
      for (final box in sprite.isLow ? boxes.reversed : boxes) {
        if (_isInWay(box, sprite.box)) {
          sprite.shift += sprite.isLow ? box.top - sprite.box.bottom : box.bottom - sprite.box.top;
        }
      }
      boxes.add(sprite.box);
    }
  }

  /// Those that only touch are not. Sums are never quite exact.
  static bool _isInWay(StyledBox a, StyledBox b) =>
      a.top < b.bottom - _touch && b.top < a.bottom - _touch && a.left < b.right - _touch && b.left < a.right - _touch;

  static const _touch = 0.01;
}
