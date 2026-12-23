import 'dart:math';

import 'font_face.dart';
import 'styled_file.dart';
import 'styled_line.dart';
import 'styled_shape.dart';

/// What has to be known about the canvas of a file to put lines on it.
///
/// All lengths count in its dots from top to bottom. Files may have others from left to right, but their letters are
/// never drawn wider for that.
class StyledCanvas {
  StyledCanvas(StyledFile file, {({int width, int height})? video})
    : this._(file, file.layout ?? video ?? (width: file.width, height: file.height));

  StyledCanvas._(this.file, ({int width, int height}) layout)
    : width = file.height * layout.width / layout.height,
      videoDot = file.height / layout.height;

  final StyledFile file;
  final double width;

  double get height => file.height.toDouble();

  /// How long a dot of the video is, which is what glows count in.
  final double videoDot;

  /// How long one of the file's dots from left to right is.
  double get across => width / file.width;

  /// What edges and shadows count in.
  double get edgeX => file.isEdgeScaled ? across : videoDot;
  double get edgeY => file.isEdgeScaled ? 1 : videoDot;

  /// How far away the eye is, for what is turned away from it.
  double get distance => 312.5 * videoDot;
}

/// A piece of text to be measured and drawn. Lengths count in heights of the letters. [weight] is for those that the font
/// does not have.
///
/// Text from top to bottom is a line that lies on its side. Letters that are upright in it lean back on the line.
typedef StyledLetters = ({
  String text,
  FontFace? face,
  int weight,
  double spacing,
  bool hasKerning,
  bool isRightToLeft,
  bool isUpright,
});

/// How wide letters are, which only what draws them knows.
typedef MeasureLetters = double Function(StyledLetters letters);

/// Letters that look the same and stand side by side, or a shape among them.
class StyledSegment {
  StyledSegment._({
    required this.pen,
    required this.reach,
    required this.width,
    required this.sung,
    required this.karaoke,
    this.letters,
    this.em = 0,
    this.shape = StyledShape.empty,
    this.shapeScale = 0,
  });

  final StyledPen pen;

  /// Null for a shape.
  final StyledLetters? letters;

  /// How high letters are that take up their whole height, before they are stretched.
  final double em;

  /// Its top is at the top of the line.
  final StyledShape shape;
  final double shapeScale;
  final double width;

  /// How far it goes up and down from the foot of the line.
  final FontReach reach;
  final double sung;
  final Karaoke? karaoke;

  /// Where it begins, and where the foot of the letters is, seen from the beginning of the block.
  double left = 0;
  double foot = 0;

  /// What the font lacks is made up for.
  bool get isThickened => switch (letters?.face) {
    final FontFace face => isFaceThickened(face, weight: pen.weight),
    null => false,
  };

  bool get isLeaning => pen.isItalic && !(letters?.face?.isItalic ?? letters == null);
}

/// The words of a line as they stand together. Where they are on screen comes later, since that may change all the
/// time.
class StyledBlock {
  StyledBlock._(this.segments, {required this.left, required this.right, required this.top, required this.bottom});

  final List<StyledSegment> segments;

  /// Around the words, seen from where the first line would begin if it were on the left.
  final double left;
  final double right;
  final double top;
  final double bottom;

  /// How far the edges reach out of it, to the sides, above and below.
  ({double side, double top, double bottom}) edge = (side: 0, top: 0, bottom: 0);

  double get width => right - left;

  double get height => bottom - top;

  /// The point that a place in the file means, given which side of the words it is on.
  StyledPlace findBase(int alignment) => (
    x: switch (alignment % 3) {
      1 => left,
      2 => (left + right) / 2,
      _ => right,
    },
    y: switch (alignment) {
      >= 7 => top,
      >= 4 => (top + bottom) / 2,
      _ => bottom,
    },
  );
}

/// Letters, spaces or an end of a line. Lines are only broken between words.
class _Piece {
  _Piece(this.run, this.text, this.segment);

  final StyledRun run;
  final String text;
  final StyledSegment segment;

  bool get isBreak => text == '\n';

  bool get isSpace => text.startsWith(' ');

  /// What does not count at the beginning and at the end of a line.
  bool get isBlank => isSpace || isBreak;
}

/// The pieces from one to before another.
typedef _Row = ({int start, int end, bool isBrokenBefore});

/// Puts words side by side and one line below the other.
class StyledSetter {
  StyledSetter(this._canvas, {required this.fonts, required this.measure});

  final StyledCanvas _canvas;
  final FontBook fonts;
  final MeasureLetters measure;

  /// How often words are moved down before lines are even enough.
  static const _mostRounds = 200;

  static final _splitter = RegExp(r'\n| +|[^ \n]+');

  /// From where on letters stand upright in text from top to bottom, which leaves out those of Europe.
  static final _uprightSplitter = RegExp('\n| +|[^ \n\u02F1-\u{10FFFF}]+|[\u02F1-\u{10FFFF}]+', unicode: true);
  static const _firstUpright = 0x02F1;

  /// Null when there is nothing to see. [room] is how wide lines may get.
  StyledBlock? set(StyledLook look, {required double room}) {
    // Files that do not ask for it have all pieces side by side as they are written.
    final isRightToLeft = look.pen.isDirectionFree ? _isRightToLeft(look) : null;
    final pieces = [
      for (final run in look.runs)
        if (run.shape case final StyledShapeCode code)
          _Piece(run, '', _setShape(run, code))
        else
          for (final part in (isVertical(run.pen.family) ? _uprightSplitter : _splitter).allMatches(run.text))
            _Piece(run, part[0]!, _setLetters(run, part[0]!, isRightToLeft: isRightToLeft ?? false)),
    ];
    if (pieces.isEmpty) {
      return null;
    }

    final rows = _breakRows(pieces, wrapping: look.wrapping, room: room);
    return _stack(rows, pieces, alignment: look.alignment, room: room, isRightToLeft: isRightToLeft);
  }

  StyledSegment _setLetters(StyledRun run, String text, {required bool isRightToLeft}) {
    final pen = run.pen;
    final face = fonts.find(pen.family, weight: pen.weight, isItalic: pen.isItalic);
    final (:ascent, :descent) = face?.reach ?? FontFace.usualReach;
    final em = pen.size / (ascent + descent);
    final isUpright = isVertical(pen.family) && text.codeUnitAt(0) >= _firstUpright;
    final spacing = em == 0 ? 0.0 : pen.spacing * _canvas.across / em;
    final letters = (
      text: face != null && face.isSymbol ? _toSymbols(text) : text,
      face: face,
      weight: face?.weight ?? pen.weight,
      spacing: spacing,
      hasKerning: _canvas.file.hasKerning,
      isRightToLeft: isRightToLeft,
      isUpright: isUpright,
    );
    final width = switch (text) {
      '\n' => 0.0,
      _ when isUpright => text.runes.length * (1 + spacing),
      _ => measure(letters),
    };
    return StyledSegment._(
      pen: pen,
      letters: letters,
      em: em,
      width: width * em * pen.scaleX,
      reach: (ascent: ascent * em * pen.scaleY, descent: descent * em * pen.scaleY),
      sung: run.sung,
      karaoke: run.karaoke,
    );
  }

  static String _toSymbols(String text) => String.fromCharCodes([
    for (final letter in text.runes) letter > 0x20 && letter < 0x100 ? letter + FontFace.symbolOffset : letter,
  ]);

  StyledSegment _setShape(StyledRun run, StyledShapeCode code) {
    final shape = readShape(code.commands);
    return StyledSegment._(
      pen: run.pen,
      shape: shape,
      shapeScale: code.scale,
      width: shape.width * code.scale * run.pen.scaleX * _canvas.across,
      reach: (ascent: (shape.height * code.scale - code.lift) * run.pen.scaleY, descent: code.lift * run.pen.scaleY),
      sung: run.sung,
      karaoke: run.karaoke,
    );
  }

  /// Those last read, as shapes often move without changing.
  final _shapes = <String, StyledShape>{};
  static const _mostShapes = 100;

  StyledShape readShape(String commands) {
    if (_shapes.length > _mostShapes) {
      _shapes.clear();
    }
    return _shapes[commands] ??= StyledShape.read(commands);
  }

  static List<_Row> _breakRows(List<_Piece> pieces, {required Wrapping wrapping, required double room}) {
    final places = [0.0];
    for (final piece in pieces) {
      places.add(places.last + piece.segment.width);
    }
    final rows = <_Row>[];
    var start = 0;
    var isBroken = false;
    int? space;
    void end(int at, {required bool byFile}) {
      rows.add((start: start, end: at, isBrokenBefore: isBroken));
      (start, isBroken, space) = (at, !byFile, null);
    }

    for (final (index, piece) in pieces.indexed) {
      if (piece.isBreak) {
        if (index + 1 < pieces.length) {
          end(index + 1, byFile: true);
        }
      } else if (piece.isSpace) {
        space = index;
      } else if (wrapping != Wrapping.none && space != null && places[index + 1] - places[start] >= room) {
        end(space! + 1, byFile: false);
      }
    }
    end(pieces.length, byFile: true);
    return wrapping == Wrapping.even ? _evenOut(rows, pieces, places) : rows;
  }

  /// Moves words down for as long as that brings two lines closer to the same length.
  static List<_Row> _evenOut(List<_Row> rows, List<_Piece> pieces, List<double> places) {
    double measure(int start, int end) {
      var last = end;
      while (last > start + 1 && pieces[last - 1].isBlank) {
        last--;
      }
      return places[last] - places[start];
    }

    var isDone = false;
    for (var round = 0; round < _mostRounds && !isDone; round++) {
      isDone = true;
      for (var i = 0; i + 1 < rows.length; i++) {
        final (upper, lower) = (rows[i], rows[i + 1]);
        final word = lower.isBrokenBefore ? _findLastWord(upper, pieces) : upper.start;
        if (word <= upper.start) {
          continue;
        }

        final difference = (measure(upper.start, upper.end) - measure(lower.start, lower.end)).abs();
        if ((measure(upper.start, word) - measure(word, lower.end)).abs() < difference) {
          rows[i] = (start: upper.start, end: word, isBrokenBefore: upper.isBrokenBefore);
          rows[i + 1] = (start: word, end: lower.end, isBrokenBefore: true);
          isDone = false;
        }
      }
    }
    return rows;
  }

  /// A word may be made of several pieces.
  static int _findLastWord(_Row row, List<_Piece> pieces) {
    var at = row.end;
    while (at > row.start && pieces[at - 1].isBlank) {
      at--;
    }
    while (at > row.start && !pieces[at - 1].isBlank) {
      at--;
    }
    return at;
  }

  StyledBlock _stack(
    List<_Row> rows,
    List<_Piece> pieces, {
    required int alignment,
    required double room,
    required bool? isRightToLeft,
  }) {
    final segments = <StyledSegment>[];
    var (left, right, top, foot) = (double.infinity, double.negativeInfinity, 0.0, 0.0);
    var side = 0.0;
    ({double above, double below, double edge, double side})? last;
    double? topEdge;
    for (final row in rows) {
      var kept = pieces.sublist(row.start, row.end);
      if (kept.any((piece) => !piece.isBlank)) {
        kept = kept.sublist(
          kept.indexWhere((piece) => !piece.isBlank),
          kept.lastIndexWhere((piece) => !piece.isBlank) + 1,
        );
      }
      final extent = _measureRow(kept);
      foot += last == null ? 0 : last.below + extent.above;
      if (last == null) {
        top = -extent.above;
      }
      topEdge ??= extent.edge;
      last = extent;
      side = max(side, extent.side);

      final joined = kept.first.isBlank ? const <StyledSegment>[] : _join(kept);
      final width = joined.fold(0.0, (sum, segment) => sum + segment.width);
      var at = switch (alignment % 3) {
        1 => 0.0,
        2 => (room - width) / 2,
        _ => room - width,
      };
      if (joined.isNotEmpty) {
        (left, right) = (min(left, at), max(right, at + width));
      }
      for (final segment in _order(joined, isRightToLeft: isRightToLeft)) {
        segments.add(
          segment
            ..left = at
            ..foot = foot,
        );
        at += segment.width;
      }
    }
    final isEmpty = left > right;
    return StyledBlock._(
      segments,
      left: isEmpty ? 0 : left,
      right: isEmpty ? 0 : right,
      top: top,
      bottom: foot + last!.below,
    )..edge = (side: side, top: topEdge!, bottom: last.edge);
  }

  /// A line with nothing in it is half as high.
  ({double above, double below, double edge, double side}) _measureRow(List<_Piece> pieces) {
    final part = pieces.every((piece) => piece.isBreak) ? 0.5 : 1.0;
    var (above, below, edge, side) = (0.0, 0.0, 0.0, 0.0);
    for (final _Piece(:segment) in pieces) {
      above = max(above, segment.reach.ascent * part);
      below = max(below, segment.reach.descent * part);
      edge = max(edge, segment.pen.edgeY * _canvas.edgeY);
      side = max(side, segment.pen.edgeX * _canvas.edgeX);
    }
    return (above: above, below: below, edge: edge, side: side);
  }

  /// Words that look the same are drawn at once.
  static List<StyledSegment> _join(List<_Piece> pieces) {
    final joined = <StyledSegment>[];
    StyledRun? run;
    for (final piece in pieces) {
      final segment = piece.segment;
      final letters = piece.run == run ? joined.last.letters : null;
      if (letters != null && letters.isUpright == segment.letters?.isUpright) {
        final before = joined.removeLast();
        joined.add(
          StyledSegment._(
            pen: segment.pen,
            letters: (
              text: letters.text + segment.letters!.text,
              face: letters.face,
              weight: letters.weight,
              spacing: letters.spacing,
              hasKerning: letters.hasKerning,
              isRightToLeft: letters.isRightToLeft,
              isUpright: letters.isUpright,
            ),
            em: segment.em,
            width: before.width + segment.width,
            reach: segment.reach,
            sung: segment.sung,
            karaoke: segment.karaoke,
          ),
        );
      } else {
        joined.add(segment);
      }
      run = piece.run;
    }
    return joined;
  }

  static final _rightToLeft = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]');
  static final _direction = RegExp(r'\p{L}', unicode: true);

  /// Null for what has no direction of its own, such as numbers.
  static bool? _findDirection(String text) => switch (_direction.firstMatch(text)?[0]) {
    null => null,
    final letter => _rightToLeft.hasMatch(letter),
  };

  static bool _isRightToLeft(StyledLook look) =>
      look.runs.map((run) => _findDirection(run.text)).nonNulls.firstOrNull ?? false;

  /// Hebrew and Arabic go the other way, also within a line that does not.
  static List<StyledSegment> _order(List<StyledSegment> segments, {required bool? isRightToLeft}) {
    if (isRightToLeft == null) {
      return segments;
    }

    final isForeign = [
      for (final segment in segments) (_findDirection(segment.letters?.text ?? '') ?? isRightToLeft) != isRightToLeft,
    ];
    final ordered = <StyledSegment>[];
    var at = 0;
    while (at < segments.length) {
      var end = at + 1;
      while (isForeign[at] && end < segments.length && isForeign[end]) {
        end++;
      }
      ordered.addAll(segments.sublist(at, end).reversed);
      at = end;
    }
    return isRightToLeft ? ordered.reversed.toList() : ordered;
  }
}
