import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../theme.dart';
import 'page_layout.dart';

/// One page of text over the whole screen, with where it is in the book below it.
class TextPageView extends StatelessWidget {
  const TextPageView({
    super.key,
    required this.page,
    required this.getPicture,
    required this.heading,
    required this.progress,
  });

  final BookPage page;
  final ImageProvider Function(PictureBlock picture) getPicture;
  final String heading;
  final String progress;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ColoredBox(
      color: page.look.paints.paper,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            label: page.text,
            child: CustomPaint(
              painter: _PagePainter(page: page, color: page.look.paints.quiet),
              isComplex: true,
            ),
          ),
          for (final piece in page.pieces)
            if (piece case PicturePiece(:final place, :final picture))
              Positioned.fromRect(
                rect: place,
                child: Image(
                  image: getPicture(picture),
                  fit: BoxFit.contain,
                  semanticLabel: picture.description,
                  errorBuilder: (_, _, _) => Center(
                    child: Text(picture.description, style: _footer, textAlign: TextAlign.center),
                  ),
                ),
              ),
          Positioned(
            left: page.look.pageArea.left,
            right: page.look.screen.width - page.look.pageArea.right,
            bottom: page.look.footer,
            child: Row(
              spacing: 40,
              children: [
                Expanded(
                  child: Text(heading, style: _footer, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                Text(progress, style: _footer),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  TextStyle get _footer => TextStyles.small.copyWith(color: page.look.paints.quiet);
}

class _PagePainter extends CustomPainter {
  const _PagePainter({required this.page, required this.color});

  static const _dot = 3.0;
  static const _dotGap = 26.0;
  static const _overhang = 12.0;

  final BookPage page;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (final piece in page.pieces) {
      switch (piece) {
        case LinesPiece(:final place, :final painter, :final above):
          canvas
            ..save()
            // Letters that lean may reach past the edge of the column.
            ..clipRect(Rect.fromLTRB(place.left - _overhang, place.top, place.right + _overhang, place.bottom));
          painter.paint(canvas, place.topLeft.translate(0, -above));
          canvas.restore();
        case RulePiece(:final place):
          for (final step in [-1, 0, 1]) {
            canvas.drawCircle(place.center.translate(step * _dotGap, 0), _dot, Paint()..color = color);
          }
        case PicturePiece():
          break;
      }
    }
  }

  @override
  bool shouldRepaint(_PagePainter old) => old.page != page || old.color != color;
}
