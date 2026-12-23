import 'dart:math';

enum ShapeStep { start, line, curve }

/// A shape drawn with lines and curves.
class StyledShape {
  const StyledShape._(this.steps, {required this.left, required this.top, required this.right, required this.bottom});

  /// Reads commands such as `m 0 0 l 10 0 10 10`. What makes no sense is passed over.
  factory StyledShape.read(String commands) => _Tracer().trace(_readTokens(commands));

  static const empty = StyledShape._([], left: 0, top: 0, right: 0, bottom: 0);

  /// Each part begins with a start and is closed at its end. A curve has two points that pull on it before its end.
  final List<({ShapeStep step, List<Point<double>> points})> steps;

  /// Around all points, also those that only pull on curves.
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;

  double get height => bottom - top;
}

/// More than this no TV draws in time.
const _mostPoints = 20000;

enum _Kind { start, move, line, curve, spline }

typedef _Token = ({_Kind kind, Point<double> at});

final _part = RegExp(r'[a-zA-Z]|[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?');

/// Splits the commands into one point each. A command goes on for as long as numbers follow.
List<_Token> _readTokens(String commands) {
  final tokens = <_Token>[];
  var command = '';
  double? across;
  int? splineAt;
  final waiting = <Point<double>>[];

  void addAll(_Kind kind) {
    tokens.addAll([for (final point in waiting) (kind: kind, at: point)]);
    waiting.clear();
  }

  void add(Point<double> point) {
    waiting.add(point);
    switch (command) {
      case 'm' || 'n' when tokens.isEmpty:
        addAll(_Kind.start);
      case 'm':
        addAll(_Kind.start);
      case 'n':
        addAll(_Kind.move);
      case 'l' when tokens.isNotEmpty:
        addAll(_Kind.line);
      case 'b' when tokens.isNotEmpty:
        if (waiting.length == 3) {
          addAll(_Kind.curve);
        }
      case 's' when tokens.isNotEmpty:
        if (waiting.length == 3) {
          splineAt = tokens.length - 1;
          addAll(_Kind.spline);
          command = 'p';
        }
      case 'p' when tokens.length >= 3:
        addAll(_Kind.spline);
      case _:
        waiting.clear();
    }
  }

  for (final part in _part.allMatches(commands)) {
    if (tokens.length >= _mostPoints) {
      break;
    }

    final text = part[0]!;
    final number = double.tryParse(text);
    if (number == null) {
      across = null;
      waiting.clear();
      command = text;
      // Closes a spline by going on over its first points.
      if (command == 'c' && splineAt != null) {
        tokens.addAll([
          for (final token in tokens.sublist(splineAt!, splineAt! + 3)) (kind: _Kind.spline, at: token.at),
        ]);
        splineAt = null;
      }
    } else if (across == null) {
      across = number.clamp(-_farthest, _farthest).toDouble();
    } else {
      add(Point(across, number.clamp(-_farthest, _farthest).toDouble()));
      across = null;
    }
  }
  return tokens;
}

const _farthest = 1000000;

class _Tracer {
  final _steps = <({ShapeStep step, List<Point<double>> points})>[];
  bool _isStarted = false;
  double _left = double.infinity;
  double _top = double.infinity;
  double _right = double.negativeInfinity;
  double _bottom = double.negativeInfinity;

  StyledShape trace(List<_Token> tokens) {
    var pen = const Point<double>(0, 0);
    var at = 0;
    while (at < tokens.length) {
      final (:kind, at: point) = tokens[at];
      _reach(point);
      switch (kind) {
        case _Kind.start || _Kind.move:
          pen = point;
          // Only a proper start ends what was begun.
          _isStarted = _isStarted && kind == _Kind.move;
          at++;
        case _Kind.line:
          _start(pen);
          _steps.add((step: ShapeStep.line, points: [point]));
          at++;
        case _Kind.curve:
          final points = [for (final token in tokens.sublist(at, at + 3)) token.at]..forEach(_reach);
          _start(tokens[at - 1].at);
          _steps.add((step: ShapeStep.curve, points: points));
          at += 3;
        case _Kind.spline:
          // Three points of its own begin a spline. Each further one takes it on from the three before.
          final isFirst = at < 3 || tokens[at - 1].kind != _Kind.spline;
          final from = isFirst ? at - 1 : at - 3;
          if (from + 4 <= tokens.length) {
            _addSpline([for (final token in tokens.sublist(from, from + 4)) token.at]..forEach(_reach));
          }
          at += isFirst ? 3 : 1;
      }
    }
    return _steps.isEmpty && _left > _right
        ? StyledShape.empty
        : StyledShape._(_steps, left: _left, top: _top, right: _right, bottom: _bottom);
  }

  void _start(Point<double> point) {
    if (!_isStarted) {
      _steps.add((step: ShapeStep.start, points: [point]));
      _isStarted = true;
    }
  }

  void _reach(Point<double> point) {
    _left = min(_left, point.x);
    _top = min(_top, point.y);
    _right = max(_right, point.x);
    _bottom = max(_bottom, point.y);
  }

  void _addSpline(List<Point<double>> points) {
    final [a, b, c, d] = points;
    final (first, middle, last) = ((b - a) * (1 / 3), (c - b) * (1 / 3), (d - c) * (1 / 3));
    _start(b + (middle - first) * 0.5);
    _steps.add((step: ShapeStep.curve, points: [b + middle, c - middle, c + (last - middle) * 0.5]));
  }
}
