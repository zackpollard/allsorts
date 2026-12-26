import 'dart:math';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

/// The fonts that come with videos, as the engine knows them. It cannot forget one again, so none is handed to it twice,
/// and no more than fits.
class StyledFonts {
  StyledFonts._();

  static final shared = StyledFonts._();

  static const _mostBytes = 96 * 1024 * 1024;

  final _names = <String, String>{};
  int _bytes = 0;

  bool has(FontFace face) => _names.containsKey(face.id);

  /// Returns whether letters can be drawn with it from now on.
  Future<bool> add(FontFace face, {required Logger logger}) async {
    final isKnown = has(face);
    final hasRoom = _bytes + face.size <= _mostBytes;
    if (!isKnown && !hasRoom && face.hasBytes) {
      logger.debug('No room for the font ${face.id}, as $_bytes bytes of others are there since the app started');
    }
    if (isKnown || !hasRoom) {
      face.dropBytes();
      return isKnown;
    }

    final bytes = face.takeBytes();
    if (bytes == null) {
      return false;
    }

    final name = 'styled ${_names.length}';
    _bytes += face.size;
    _names[face.id] = name;
    await ui.loadFontFromList(bytes, fontFamily: name);
    return true;
  }

  String? _nameOf(FontFace? face) => _names[face?.id];
}

/// A stretch of a text that is drawn on its own.
typedef TextPart = ({int from, int to, double left, bool isRightToLeft});

/// Turns letters into something that can be drawn, and keeps what it made last.
///
/// Letters are set at one size and then scaled, so that the same ones serve while a line grows or shrinks.
class StyledScribe {
  StyledScribe(this.around);

  /// Letters are set this high.
  static const em = 64.0;
  static const _kept = 600;

  /// The style of what is around the subtitles. Letters that no font of the video has come in its typeface.
  final TextStyle around;

  final _paragraphs = <Object, ui.Paragraph>{};
  final _widths = <StyledLetters, double>{};

  final _cells = Expando<List<ui.GlyphInfo>>();

  /// Those of a shape go together with it, as there may be a new one of thousands of points for every picture of a film.
  final _paths = Expando<Path>();
  final _cuts = Expando<Map<Object, Path>>();

  double measure(StyledLetters letters) => _keep(_widths, letters, () => _set(letters, Paint()).maxIntrinsicWidth / em);

  ui.Paragraph write(StyledLetters letters, {required int color, double? stroke}) =>
      _keep(_paragraphs, (letters, color, stroke), () => _set(letters, paintWith(color, stroke: stroke)));

  ui.Paragraph _set(StyledLetters letters, Paint paint) {
    final usual = [?around.fontFamily, ...?around.fontFamilyFallback];
    final builder =
        ui.ParagraphBuilder(
            ui.ParagraphStyle(
              textAlign: TextAlign.left,
              textDirection: letters.isRightToLeft ? TextDirection.rtl : TextDirection.ltr,
            ),
          )
          ..pushStyle(
            ui.TextStyle(
              foreground: paint,
              fontFamily: StyledFonts.shared._nameOf(letters.face) ?? usual.firstOrNull,
              fontFamilyFallback: usual,
              fontSize: em,
              fontWeight: FontWeight(letters.weight),
              letterSpacing: letters.spacing * em,
              fontFeatures: [
                if (!letters.hasKerning) const FontFeature.disable('kern'),
                if (letters.spacing != 0) const FontFeature.disable('liga'),
                if (letters.isUpright) const FontFeature.enable('vert'),
              ],
            ),
          )
          // The engine would leave out a space at the end of what is read from the right.
          ..addText(letters.isRightToLeft ? letters.text.replaceAll(' ', '\u00a0') : letters.text);
    return builder.build()..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  /// The stretches of [paragraph] whose letters all pass [test], and where each begins. A new one also begins where text
  /// is read the other way or goes on elsewhere, as numbers among Hebrew words do.
  Iterable<TextPart> findParts(ui.Paragraph paragraph, bool Function(Rect cell) test) sync* {
    TextPart? part;
    // Where the next letter stands if it goes on from there. Sums are never quite exact.
    var end = 0.0;
    for (final cell in _cells[paragraph] ??= _measureCells(paragraph)) {
      final ui.GlyphInfo(graphemeClusterCodeUnitRange: range, graphemeClusterLayoutBounds: bounds) = cell;
      final isRightToLeft = cell.writingDirection == TextDirection.rtl;
      final (near, far) = isRightToLeft ? (bounds.right, bounds.left) : (bounds.left, bounds.right);
      final isShown = test(bounds);
      final goesOn = isShown && part?.isRightToLeft == isRightToLeft && (near - end).abs() < 1;
      if (part != null && !goesOn) {
        yield part;
        part = null;
      }
      if (isShown) {
        part = (
          from: part?.from ?? range.start,
          to: range.end,
          left: min(part?.left ?? bounds.left, bounds.left),
          isRightToLeft: isRightToLeft,
        );
        end = far;
      }
    }
    if (part != null) {
      yield part;
    }
  }

  static List<ui.GlyphInfo> _measureCells(ui.Paragraph paragraph) {
    final cells = <ui.GlyphInfo>[];
    var cell = paragraph.getGlyphInfoAt(0);
    while (cell != null) {
      cells.add(cell);
      cell = paragraph.getGlyphInfoAt(cell.graphemeClusterCodeUnitRange.end);
    }
    return cells;
  }

  Path outline(StyledShape shape) => _paths[shape] ??= _trace(shape);

  /// What a shape shows of a line, or leaves of [outOf] when it takes something away. Lines often share one, and to work
  /// it out takes longer than to draw them.
  Path cut(StyledShape shape, {required double scaleX, required double scaleY, Rect? outOf}) =>
      (_cuts[shape] ??= {}).putIfAbsent((scaleX, scaleY, outOf), () {
        final inner = outline(shape).transform(Matrix4.diagonal3Values(scaleX, scaleY, 1).storage);
        return outOf == null ? inner : Path.combine(PathOperation.difference, Path()..addRect(outOf), inner);
      });

  static V _keep<K, V>(Map<K, V> all, K key, V Function() make) {
    final known = all.remove(key);
    if (known == null && all.length >= _kept) {
      all.keys.take(_kept ~/ 2).toList().forEach(all.remove);
    }
    return all[key] = known ?? make();
  }
}

Paint paintWith(int color, {double? stroke}) {
  final paint = Paint()..color = Color(0xFF000000 | color);
  if (stroke != null) {
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
  }
  return paint;
}

Path _trace(StyledShape shape) {
  final path = Path();
  for (final (index, (:step, :points)) in shape.steps.indexed) {
    switch ((step, points)) {
      case (ShapeStep.start, [final to]):
        if (index > 0) {
          path.close();
        }
        path.moveTo(to.x, to.y);
      case (ShapeStep.line, [final to]):
        path.lineTo(to.x, to.y);
      case (ShapeStep.curve, [final a, final b, final to]):
        path.cubicTo(a.x, a.y, b.x, b.y, to.x, to.y);
    }
  }
  return path..close();
}
