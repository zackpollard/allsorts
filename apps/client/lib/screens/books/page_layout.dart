import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'page_look.dart';

/// Something on a page of text, at a place on the screen.
sealed class PagePiece {
  const PagePiece(this.place);

  final Rect place;
}

/// Some lines of a paragraph.
class LinesPiece extends PagePiece {
  const LinesPiece(super.place, {required this.painter, this.above = 0, this.text = ''});

  final TextPainter painter;

  /// How much of the paragraph stands before these lines, on this page or the one before.
  final double above;
  final String text;
}

class PicturePiece extends PagePiece {
  const PicturePiece(super.place, {required this.picture});

  final PictureBlock picture;
}

/// A gap between two scenes.
class RulePiece extends PagePiece {
  const RulePiece(super.place);
}

class BookPage implements TextPage {
  const BookPage({required this.look, required this.start, required this.end, required this.pieces});

  /// What it was made for. Pages of an old look stay on screen until the new ones are ready.
  final PageLook look;

  @override
  final int start;
  @override
  final int end;
  final List<PagePiece> pieces;

  String get text => [
    for (final piece in pieces)
      if (piece is LinesPiece && piece.text.isNotEmpty) piece.text,
  ].join('\n');
}

/// Fills pages with the text of a book.
class PageLayout {
  PageLayout({required this.book, required this.look, required this.isRightToLeft});

  /// How long to work before the screen may move again.
  static const _slice = Duration(milliseconds: 5);
  static const _measuredTogether = 6;

  final Epub book;
  final PageLook look;
  final bool isRightToLeft;

  final _pages = <BookPage>[];
  final _sizes = <PictureBlock, PictureSize?>{};
  var _pieces = <PagePiece>[];

  /// Null until there is something on the page.
  int? _start;
  int _end = 0;
  int _column = 0;

  /// How far down the column the next line goes.
  double _y = 0;

  /// What goes beside the next line, such as the number in a list.
  ({String text, TextStyle style, double indent})? _pendingMarker;

  TextDirection get _direction => isRightToLeft ? TextDirection.rtl : TextDirection.ltr;

  bool get _isAtTop => _y == 0;

  double get _room => look.columnSize.height - _y;

  Future<List<BookPage>> make(List<BookBlock> blocks) async {
    await _measure([...blocks.whereType<PictureBlock>()]);
    if (blocks case [final PictureBlock picture]) {
      _fillPage(picture);
      return _pages;
    }

    final watch = Stopwatch()..start();
    for (final block in blocks) {
      switch (block) {
        case TextBlock():
          _addText(block);
        case PictureBlock():
          _addPicture(block);
        case RuleBlock():
          _addRule(block);
      }
      if (watch.elapsed > _slice) {
        await Future<void>.delayed(Duration.zero);
        watch.reset();
      }
    }
    _endPage();
    return _pages;
  }

  Future<void> _measure(List<PictureBlock> pictures) async {
    for (var start = 0; start < pictures.length; start += _measuredTogether) {
      await Future.wait([
        for (final picture in pictures.skip(start).take(_measuredTogether))
          book.getPictureSize(picture.path).then((size) => _sizes[picture] = size),
      ]);
    }
  }

  /// Covers and plates have a page to themselves, however many columns there are.
  void _fillPage(PictureBlock picture) {
    final area = look.pageArea;
    final size = _sizeOf(picture, area.size);
    if (size != null) {
      final place = Rect.fromCenter(center: area.center, width: size.width, height: size.height);
      _pages.add(
        BookPage(
          look: look,
          start: picture.start,
          end: picture.end,
          pieces: [PicturePiece(place, picture: picture)],
        ),
      );
    } else if (picture.description.isNotEmpty) {
      _addText(_describe(picture));
      _endPage();
    }
  }

  void _addText(TextBlock block) {
    final style = look.styleOf(block);
    final indent = look.indentOf(block);
    final width = look.columnSize.width - indent;
    final painter = _newPainter(
      TextSpan(style: style, children: [for (final run in block.runs) _spanOf(run, style)]),
      placement: block.placement,
    )..layout(minWidth: width, maxWidth: width);
    final lineHeight = look.lineHeightOf(block);
    final lines = (painter.height / lineHeight).round();
    if (!block.isContinued && !_isAtTop) {
      _y += look.gapBefore(block);
    }
    // A heading at the bottom of a page says nothing about what comes next.
    if (block.heading > 0 && !_isAtTop && _room < lines * lineHeight + look.roomAfterHeading) {
      _endColumn();
    }
    if (block.marker case final String marker) {
      _pendingMarker = (text: marker, style: style, indent: indent);
    }

    var line = 0;
    while (line < lines) {
      final count = _countLines(lines - line, isStart: line == 0, room: _room / lineHeight);
      if (count == 0) {
        _endColumn();
        continue;
      }

      final start = _offsetOf(painter, line * lineHeight + lineHeight / 2, isFirst: line == 0);
      final end = line + count == lines
          ? block.length
          : _offsetOf(painter, (line + count) * lineHeight + lineHeight / 2, isFirst: false);
      _addMarker(lineHeight);
      _add(
        LinesPiece(
          _place(isRightToLeft ? 0 : indent, width, count * lineHeight),
          painter: painter,
          above: line * lineHeight,
          text: painter.plainText.substring(start, max(start, end)),
        ),
        start: block.start + start,
        end: block.start + end,
      );
      line += count;
    }
  }

  /// Stands beside the first line, in the room left by the indent.
  void _addMarker(double lineHeight) {
    final marker = _pendingMarker;
    if (marker == null) {
      return;
    }

    _pendingMarker = null;
    final painter = _newPainter(TextSpan(text: marker.text, style: marker.style))..layout();
    final gap = look.fontSize * 0.45;
    final left = isRightToLeft
        ? look.columnSize.width - marker.indent + gap
        : max(0.0, marker.indent - gap - painter.width);
    _pieces.add(LinesPiece(_place(left, painter.width, lineHeight), painter: painter));
  }

  /// How many lines go into what is left of the column. Leaves no line of a paragraph on its own.
  int _countLines(int left, {required bool isStart, required double room}) {
    // Sums of heights are not exact.
    final fit = (room + 0.01).floor();
    if (fit >= left) {
      return left;
    }

    if (isStart && fit == 1 && !_isAtTop) {
      return 0;
    }

    final count = left - fit == 1 && fit > 2 ? fit - 1 : fit;
    return _isAtTop ? max(1, count) : max(0, count);
  }

  int _offsetOf(TextPainter painter, double y, {required bool isFirst}) {
    if (isFirst) {
      return 0;
    }

    final edge = painter.getPositionForOffset(Offset(isRightToLeft ? painter.width : 0, y));
    return painter.getLineBoundary(edge).start;
  }

  void _addPicture(PictureBlock picture) {
    final size = _sizeOf(picture, look.columnSize);
    if (size == null) {
      if (picture.description.isNotEmpty) {
        _addText(_describe(picture));
      }
      return;
    }

    if (!_isAtTop) {
      _y += look.paragraphGap;
      if (size.height > _room) {
        _endColumn();
      }
    }
    final left = (look.columnSize.width - size.width) / 2;
    _add(
      PicturePiece(_place(left, size.width, size.height), picture: picture),
      start: picture.start,
      end: picture.end,
    );
  }

  void _addRule(RuleBlock rule) {
    final height = look.lineHeight * 1.5;
    if (_room < height) {
      _endColumn();
    }
    _add(RulePiece(_place(0, look.columnSize.width, height)), start: rule.start, end: rule.end);
  }

  /// In the units of the canvas. Null when it cannot be found out.
  Size? _sizeOf(PictureBlock picture, Size most) {
    final size = _sizes[picture];
    if (size == null || size.width == 0 || size.height == 0) {
      return null;
    }

    final scale = [look.pictureScale, most.width / size.width, most.height / size.height].reduce(min);
    return Size(size.width * scale, size.height * scale);
  }

  /// Stands in for a picture that is missing or of a kind that cannot be shown.
  static TextBlock _describe(PictureBlock picture) => TextBlock(
    start: picture.start,
    runs: [TextRun(picture.description, isItalic: true)],
    placement: TextPlacement.centre,
  );

  Rect _place(double left, double width, double height) =>
      look.getColumn(_column, isRightToLeft: isRightToLeft).topLeft.translate(left, _y) & Size(width, height);

  void _add(PagePiece piece, {required int start, required int end}) {
    _pieces.add(piece);
    _start ??= start;
    _end = end;
    _y += piece.place.height;
    if (_room <= 0) {
      _endColumn();
    }
  }

  void _endColumn() {
    _y = 0;
    _column++;
    if (_column >= look.columns) {
      _endPage();
    }
  }

  void _endPage() {
    if (_start case final int start) {
      _pages.add(BookPage(look: look, start: start, end: _end, pieces: _pieces));
    }
    _pieces = [];
    _start = null;
    _column = 0;
    _y = 0;
  }

  TextPainter _newPainter(TextSpan text, {TextPlacement placement = TextPlacement.start}) => TextPainter(
    text: text,
    textDirection: _direction,
    textAlign: switch (placement) {
      TextPlacement.centre => TextAlign.center,
      TextPlacement.end => TextAlign.end,
      TextPlacement.start => TextAlign.start,
    },
    // Letters from other scripts may not push the lines apart, or columns would not line up.
    strutStyle: StrutStyle.fromTextStyle(text.style!, forceStrutHeight: true),
  );

  static TextSpan _spanOf(TextRun run, TextStyle style) => TextSpan(
    text: run.text,
    style: TextStyle(
      fontStyle: run.isItalic ? FontStyle.italic : null,
      fontWeight: run.isBold ? FontWeight.w700 : null,
      fontSize: run.isSmall ? style.fontSize! * 0.7 : null,
    ),
  );
}

/// Makes the pages of [book] look like this from now on.
PageMaker<BookPage> pageMaker(Epub book, PageLook look) =>
    (blocks, {required isRightToLeft}) => PageLayout(book: book, look: look, isRightToLeft: isRightToLeft).make(blocks);
