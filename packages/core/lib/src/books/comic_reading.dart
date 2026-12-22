import 'dart:async';
import 'dart:math';

import '../observable.dart';
import 'book_preferences.dart';
import 'comic.dart';

/// What of a comic is on screen.
class ComicPlace {
  const ComicPlace(this.pages, {this.top = 0, this.width});

  /// One page, or two beside each other, in the order they are read.
  final List<int> pages;

  /// How far down a page that is larger than the screen someone is, from 0 at its top to 1 at its end.
  final double top;

  /// How much of the screen a page takes that is gone down bit by bit, up to 1. Null when all of it is shown.
  final double? width;

  int get page => pages.first;
}

/// Goes through the pages of a comic, the way each view asks for.
class ComicReading {
  ComicReading(this.comic, {required this.screenRatio, ComicView view = ComicView.page}) : _view = view;

  /// How much of the screen one press goes down a page. The rest stays in view to hold on to.
  static const _step = 0.8;

  /// Strips are drawn for something as narrow as a phone. As wide as a TV, not even one panel would fit.
  static const _stripWidth = 0.5;

  final Comic comic;

  /// The width of the screen for a height of 1.
  final double screenRatio;

  /// Null until it is known which pages to show together.
  final place = Observable<ComicPlace?>(null);

  ComicView _view;
  bool _isTurning = false;
  int _attempt = 0;

  /// How much of the page is below the screen at its top, in heights of the screen.
  double _spare = 0;

  ComicView get view => _view;

  int get pageCount => comic.pageCount;

  /// Whether the end of the last page is on screen.
  bool get isAtEnd {
    final place = this.place.value;
    return place != null && place.pages.last == pageCount - 1 && (_spare == 0 || place.top >= 1);
  }

  /// Shows a page. With [isPaired], it may turn out to be the second of the two that belong together.
  Future<void> open(int page, {bool isPaired = false}) async {
    final attempt = ++_attempt;
    _isTurning = false;
    final wanted = page.clamp(0, pageCount - 1);
    await _show(isPaired ? await _pairStart(wanted) : wanted, attempt: attempt);
  }

  /// Goes on with 1 and back with -1. Returns false at either end of the comic.
  Future<bool> turn(int direction) async {
    final place = this.place.value;
    if (place == null || _isTurning) {
      return true;
    }

    if (_spare > 0 && (direction > 0 ? place.top < 1 : place.top > 0)) {
      final top = (place.top + direction * _step / _spare).clamp(0.0, 1.0);
      this.place.value = ComicPlace(place.pages, top: top, width: place.width);
      return true;
    }

    if (direction > 0 ? place.pages.last >= pageCount - 1 : place.page <= 0) {
      return false;
    }

    final attempt = ++_attempt;
    _isTurning = true;
    try {
      final isPair = _view == ComicView.spread && direction < 0;
      final next = direction > 0
          ? place.pages.last + 1
          : (isPair ? await comic.getSpreadBefore(place.page) : place.page - 1);
      await _show(next, attempt: attempt, isFromBelow: direction < 0);
    } finally {
      if (attempt == _attempt) {
        _isTurning = false;
      }
    }
    return true;
  }

  Future<void> setView(ComicView view) {
    _view = view;
    return open(place.value?.page ?? 0, isPaired: true);
  }

  Future<void> _show(int page, {required int attempt, bool isFromBelow = false}) async {
    final size = await comic.getSize(page);
    final width = switch (size) {
      // Nobody could tell how far down it goes.
      null => null,
      final size when Comic.isStrip(size) => _stripWidth,
      _ => _view == ComicView.width ? 1.0 : null,
    };
    final pages = _view == ComicView.spread ? await comic.getSpread(page) : [page];
    if (attempt != _attempt) {
      return;
    }

    _spare = width == null || size == null || size.width <= 0
        ? 0
        : max(0, size.height / size.width * screenRatio * width - 1);
    place.value = ComicPlace(pages, top: isFromBelow && _spare > 0 ? 1 : 0, width: width);
    // The next turn then does not have to wait to know how to show them.
    for (final next in [pages.last + 1, page - 1]) {
      if (next >= 0 && next < pageCount) {
        unawaited(comic.getSize(next));
      }
    }
  }

  /// Pages come in pairs after the cover, as in a printed book.
  Future<int> _pairStart(int page) async {
    if (_view != ComicView.spread || page < 2 || page.isOdd) {
      return page;
    }

    return (await comic.getSpread(page - 1)).length > 1 ? page - 1 : page;
  }
}
