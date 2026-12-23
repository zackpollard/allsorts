import 'dart:math';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'styled_geometry.dart';
import 'styled_letters.dart';

/// Draws lines of styled subtitles the way libass does. All lengths count in dots of the file's canvas, to which the
/// canvas drawn on has been scaled.
class StyledBrush {
  StyledBrush(this._canvas, this._geometry, this._scribe);

  final Canvas _canvas;
  final StyledGeometry _geometry;
  final StyledScribe _scribe;

  /// How far letters lean whose font has none that do.
  static const _lean = 0.34;
  static const _postScriptLean = 0.176;

  /// How much wider thin letters get that are meant to be bold, at the size they are set in.
  static const _thickening = StyledScribe.em / 64;
  static const _usualUnderline = (top: 0.07, thickness: 0.073);
  static const _usualStrike = (top: -0.284, thickness: 0.05);

  static const _mostCopies = 5;

  /// How far letters of nearly all fonts reach out of their place, in parts of their height, and those of fonts that
  /// lean. [StyledGeometry.overhang] has more to spare, which would leave out letters that are in front of the eye.
  static const _overhang = 0.2;
  static const _leaningOverhang = 0.3;

  static const _clear = 255;

  /// What can be drawn of each text of a segment. It is found once, so that letters lose their edge only together with
  /// what is inside it.
  final _parts = <(StyledSegment, int), List<_Part>>{};

  StyledDetail get _detail => _geometry.detail;

  /// Shadows lie below all edges, and those below all letters.
  void paint(StyledSprite sprite) {
    if (sprite.look.pen.edge == StyledEdge.block) {
      _paintBlock(sprite);
    } else if (_detail.index < StyledDetail.plain.index) {
      _forEach(sprite, _paintShadow);
    }
    _forEach(sprite, _paintEdge);
    _forEach(sprite, _paintFill);
  }

  void _forEach(StyledSprite sprite, void Function(StyledSprite sprite, StyledSegment segment) paint) {
    for (final segment in sprite.block.segments) {
      if (segment.letters != null || _detail != StyledDetail.words && segment.shape.steps.isNotEmpty) {
        paint(sprite, segment);
      }
    }
  }

  void _paintBlock(StyledSprite sprite) {
    final pen = sprite.look.pen;
    _paintGroup(
      _geometry.findBlock(sprite),
      clearness: pen.clearness[3],
      () => _canvas.drawRect(_geometry.findBlock(sprite), paintWith(pen.colors[3])),
    );
  }

  void _paintShadow(StyledSprite sprite, StyledSegment segment) {
    final StyledSegment(:pen, :karaoke) = segment;
    final isBox = pen.edge == StyledEdge.box;
    final isHollow = pen.clearness[0] == _clear && !isBox && (karaoke == null || karaoke == Karaoke.switched);
    if (pen.shadowX == 0 && pen.shadowY == 0 || pen.clearness[3] == _clear || isHollow && !_geometry.hasEdge(pen)) {
      return;
    }

    _canvas.save();
    final shadow = _geometry.shadowOf(pen);
    _canvas.translate(shadow.dx, shadow.dy);
    _paintMask(sprite, segment, color: pen.colors[3], clearness: pen.clearness[3], isHollow: isHollow);
    _canvas.restore();
  }

  void _paintEdge(StyledSprite sprite, StyledSegment segment) {
    final StyledSegment(:pen, :karaoke, :sung, :letters) = segment;
    final isMissing = karaoke == Karaoke.edged && sung == 0;
    final isLeftOut = letters == null && _detail.index >= StyledDetail.plain.index;
    if (!_geometry.hasEdge(pen) || pen.clearness[2] == _clear || isMissing || isLeftOut) {
      return;
    }

    final isSeenThrough = pen.clearness[0] > 0 || pen.clearness[1] > 0;
    _paintMask(
      sprite,
      segment,
      color: pen.colors[2],
      clearness: pen.clearness[2],
      isHollow: isSeenThrough && pen.edge != StyledEdge.box,
      isMiddleHidden: !isSeenThrough && _geometry.sigmaOf(pen) == 0,
    );
  }

  /// Letters with their edges, or the box around them, in a single colour. The middle of letters need not be drawn when
  /// others come on top.
  void _paintMask(
    StyledSprite sprite,
    StyledSegment segment, {
    required int color,
    required int clearness,
    required bool isHollow,
    bool isMiddleHidden = false,
  }) {
    final extent = _geometry.measureSegment(sprite, segment);
    if (extent == null) {
      return;
    }

    final pen = segment.pen;
    final isBox = pen.edge == StyledEdge.box;
    _paintGroup(extent, clearness: clearness, isAlone: isHollow, () {
      _paintGroup(extent, sigma: _geometry.sigmaOf(pen), () {
        _paintIn(sprite, segment, () {
          if (isBox) {
            _canvas.drawRect(_findBox(segment), paintWith(color));
            return;
          }

          if (_geometry.hasEdge(pen)) {
            _strokeSegment(segment, color);
          }
          if (!isMiddleHidden) {
            _fillSegment(segment, paintWith(color));
          }
        });
      });
      if (isHollow) {
        _paintGroup(extent, mode: BlendMode.dstOut, () {
          _paintIn(sprite, segment, () => _fillSegment(segment, paintWith(color)));
        });
      }
    });
  }

  Rect _findBox(StyledSegment segment) {
    final StyledSegment(:pen, :reach, :width) = segment;
    // Without this, gaps show between boxes that touch.
    final (edgeX, edgeY) = (
      max(_geometry.dot, _geometry.edgeX(pen) * pen.scaleX),
      max(_geometry.dot, _geometry.edgeY(pen) * pen.scaleY),
    );
    return Rect.fromLTRB(-edgeX, -edgeY, width + edgeX, (reach.ascent + reach.descent) * pen.scaleY + edgeY);
  }

  void _paintFill(StyledSprite sprite, StyledSegment segment) {
    final StyledSegment(:pen, :sung) = segment;
    // An edge glows in place of the letters.
    final sigma = _geometry.hasEdge(pen) && pen.edge != StyledEdge.box ? 0.0 : _geometry.sigmaOf(pen);
    void paint(int index, {double from = 0, double to = 1}) {
      final extent = pen.clearness[index] == _clear || from == to ? null : _geometry.measureSegment(sprite, segment);
      if (extent == null) {
        return;
      }

      _paintGroup(extent, clearness: pen.clearness[index], sigma: sigma, () {
        _paintIn(sprite, segment, () {
          if (from > 0 || to < 1) {
            _canvas.clipRect(
              Rect.fromLTRB(
                from == 0 ? -segment.em : from * segment.width,
                -segment.em,
                to == 1 ? segment.width + segment.em : to * segment.width,
                segment.reach.ascent + segment.reach.descent + segment.em,
              ),
            );
          }
          _fillSegment(segment, paintWith(pen.colors[index]));
        });
      });
    }

    paint(0, to: sung);
    paint(1, from: sung);
  }

  /// Has what [draw] draws blend with the picture as one.
  void _paintGroup(
    Rect extent,
    VoidCallback draw, {
    int clearness = 0,
    double sigma = 0,
    BlendMode mode = BlendMode.srcOver,
    bool isAlone = false,
  }) {
    if (clearness == 0 && sigma < _geometry.dot * 0.1 && mode == BlendMode.srcOver && !isAlone) {
      return draw();
    }

    final paint = Paint()
      ..color = Color.fromARGB(255 - clearness, 0, 0, 0)
      ..blendMode = mode;
    if (sigma > 0) {
      paint.imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal);
    }
    _canvas.saveLayer(extent, paint);
    draw();
    _canvas.restore();
  }

  void _paintIn(StyledSprite sprite, StyledSegment segment, VoidCallback draw) {
    if (_geometry.findMatrix(sprite, segment) case final Matrix4 matrix) {
      _canvas
        ..save()
        ..transform(matrix.storage);
      draw();
      _canvas.restore();
    }
  }

  /// Draws edges as wide as asked for. A stroke is as wide in all directions only before it is scaled, so what is
  /// missing in one of them comes from drawing it more than once.
  void _strokeSegment(StyledSegment segment, int color) {
    final pen = segment.pen;
    final (scaleX, scaleY) = _geometry.scaleOf(segment);
    if (scaleX == 0 || scaleY == 0) {
      return;
    }

    final (x, y) = (_geometry.edgeX(pen), _geometry.edgeY(pen));
    final reach = min(x / scaleX, y / scaleY);
    final (moreX, moreY) = (x - reach * scaleX, y - reach * scaleY);
    final more = max(moreX, moreY);
    final step = max(reach * min(scaleX, scaleY), _geometry.dot);
    final copies = more < _geometry.dot / 4 ? 0 : (more / step).ceil().clamp(1, _mostCopies);
    // The one in its place comes first, as it decides which letters can be drawn.
    for (final i in [
      0,
      for (var i = 1; i <= copies; i++) ...[-i, i],
    ]) {
      _canvas.save();
      if (copies > 0) {
        _canvas.translate(moreX * i / copies, moreY * i / copies);
      }
      final stroke = reach * 2 + (segment.isThickened ? _thickening : 0);
      if (stroke == 0) {
        _fillSegment(segment, paintWith(color));
      } else if (segment.letters case final StyledLetters letters) {
        _drawLetters(segment, letters, color: color, stroke: stroke);
      } else {
        _drawShape(segment, paintWith(color, stroke: stroke));
      }
      _canvas.restore();
    }
  }

  void _fillSegment(StyledSegment segment, Paint paint) {
    final color = paint.color.toARGB32() & 0xFFFFFF;
    if (segment.letters case final StyledLetters letters) {
      if (segment.isThickened) {
        _drawLetters(segment, letters, color: color, stroke: _thickening);
      }
      _drawLetters(segment, letters, color: color);
    } else {
      _drawShape(segment, paint);
    }
  }

  void _drawShape(StyledSegment segment, Paint paint) {
    final (scaleX, scaleY) = _geometry.scaleOf(segment);
    _canvas
      ..save()
      ..scale(scaleX, scaleY)
      ..drawPath(_scribe.outline(segment.shape), paint)
      ..restore();
  }

  void _drawLetters(StyledSegment segment, StyledLetters letters, {required int color, double? stroke}) {
    final (scaleX, scaleY) = _geometry.scaleOf(segment);
    final pen = segment.pen;
    _canvas
      ..save()
      ..translate(0, segment.reach.ascent)
      ..scale(scaleX, scaleY);
    void drawStroke(FontStroke line) => _canvas.drawRect(
      Rect.fromLTWH(0, line.top * StyledScribe.em, segment.width / scaleX, line.thickness * StyledScribe.em),
      paintWith(color, stroke: stroke),
    );
    if (pen.isUnderlined) {
      drawStroke(letters.face?.underline ?? _usualUnderline);
    }
    if (pen.isStruckOut) {
      drawStroke(letters.face?.strikeThrough ?? _usualStrike);
    }
    if (letters.isUpright) {
      _drawUpright(segment, letters, color: color, stroke: stroke);
    } else {
      _drawText(segment, letters, color: color, stroke: stroke);
    }
    _canvas.restore();
  }

  /// Each letter is turned within its own square.
  void _drawUpright(StyledSegment segment, StyledLetters letters, {required int color, double? stroke}) {
    final foot = (letters.face?.cellFoot ?? FontFace.usualCellFoot) * StyledScribe.em;
    for (final (index, letter) in letters.text.runes.indexed) {
      _canvas
        ..save()
        ..translate((index * (1 + letters.spacing) + 1) * StyledScribe.em - foot, foot)
        ..rotate(-pi / 2);
      _drawText(
        segment,
        _pick(letters, String.fromCharCode(letter), spacing: 0),
        index: index,
        color: color,
        stroke: stroke,
      );
      _canvas.restore();
    }
  }

  static StyledLetters _pick(StyledLetters letters, String part, {double? spacing, bool? isRightToLeft}) => (
    text: part,
    face: letters.face,
    weight: letters.weight,
    spacing: spacing ?? letters.spacing,
    hasKerning: letters.hasKerning,
    isRightToLeft: isRightToLeft ?? letters.isRightToLeft,
    isUpright: letters.isUpright,
  );

  /// From where the canvas is, on its foot. [index] is its place among the texts of the segment.
  void _drawText(StyledSegment segment, StyledLetters letters, {int index = 0, required int color, double? stroke}) {
    _canvas.save();
    if (segment.isLeaning) {
      _canvas.skew(-(letters.face?.isPostScript ?? false ? _postScriptLean : _lean), 0);
    }
    if (segment.isThickened) {
      _canvas.translate(_thickening / 2, -_thickening / 2);
    }
    ui.Paragraph write(StyledLetters letters) => _scribe.write(letters, color: color, stroke: stroke);
    for (final (letters: part, :left) in _parts[(segment, index)] ??= _findParts(segment, letters, write)) {
      // The foot of a paragraph depends on the fonts in it, so a part has another one than the whole.
      final paragraph = write(part);
      _canvas.drawParagraph(paragraph, Offset(left, -paragraph.alphabeticBaseline));
    }
    _canvas.restore();
  }

  /// What can be drawn of a text, and where each part of it begins. The engine turns letters over that reach behind the
  /// eye, and draws them across the whole screen.
  List<_Part> _findParts(StyledSegment segment, StyledLetters letters, ui.Paragraph Function(StyledLetters) write) {
    // The engine puts half of the space before each letter.
    final left = -letters.spacing * StyledScribe.em / 2;
    final whole = [(letters: letters, left: left)];
    final pen = segment.pen;
    if (!pen.isTurned) {
      return whole;
    }

    final paragraph = write(letters);
    final (scaleX, scaleY) = _geometry.scaleOf(segment);
    final overhang = letters.face?.isItalic ?? false ? _leaningOverhang : _overhang;
    final edge = pen.edge == StyledEdge.box ? 0.0 : max(_geometry.edgeX(pen) / scaleX, _geometry.edgeY(pen) / scaleY);
    final matrix = _canvas.getTransform();
    bool isInFront(Rect cell) => StyledGeometry.isInFront(
      matrix,
      cell.translate(left, -paragraph.alphabeticBaseline).inflate(overhang * StyledScribe.em + edge),
    );
    if (isInFront(Offset.zero & Size(paragraph.maxIntrinsicWidth, paragraph.height))) {
      return whole;
    }

    return [
      for (final (:from, :to, left: start, :isRightToLeft) in _scribe.findParts(paragraph, isInFront))
        (
          letters: _pick(letters, letters.text.substring(from, to), isRightToLeft: isRightToLeft),
          // It begins with half of a space of its own.
          left: start + left * 2,
        ),
    ];
  }
}

typedef _Part = ({StyledLetters letters, double left});
