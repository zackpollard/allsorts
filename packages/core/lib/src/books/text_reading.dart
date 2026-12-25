import 'dart:async';
import 'dart:math';

import '../observable.dart';
import 'book_chapter.dart';
import 'book_exception.dart';
import 'epub.dart';

/// A page of text, as far as going from one to the next needs to know it.
abstract interface class TextPage {
  /// Where in its chapter it begins and ends, in characters.
  int get start;
  int get end;
}

/// Lays out a part of a chapter. Returns no pages when there is nothing in it to see.
typedef PageMaker<P> = Future<List<P>> Function(List<BookBlock> blocks, {required bool isRightToLeft});

typedef _PartKey = ({int chapter, int part});

class _Part<P> {
  const _Part({required this.key, required this.isLastOfChapter, required this.pages});

  final _PartKey key;
  final bool isLastOfChapter;
  final List<P> pages;
}

/// Where someone is in a book of text: which page is shown, and what comes before and after it.
/// Lays out only what is near, because a whole book would take a TV minutes.
class TextReading<P extends TextPage> {
  TextReading(this.book, {required PageMaker<P> make}) : _make = make;

  /// Enough for the page shown, the one that slides out, and what comes next on either side.
  static const _partsKept = 5;
  static const _chaptersKept = 4;

  final Epub book;
  PageMaker<P> _make;

  /// Null until the first one is ready.
  final page = Observable<P?>(null);

  final _parts = <_PartKey, Future<_Part<P>>>{};
  final _chapters = <int, Future<BookChapter>>{};
  final _known = <int, BookChapter>{};
  _Part<P>? _part;
  int _index = 0;

  /// What was opened or turned to last. New sizes of text begin here, so that going through them loses no ground.
  BookPlace _place = (chapter: 0, offset: 0);
  bool _isTurning = false;
  int _attempt = 0;

  /// What comes after the part shown and what came before it, once it is laid out.
  final _ready = <int, _Part<P>>{};

  /// The part that turned out to have nothing to see after it, such as only a picture that is missing.
  _PartKey? _end;

  BookPlace get place => _place;

  double get progress => book.progressAt(_place);

  /// Whether the page shown is the last of the book.
  bool get isAtEnd {
    final part = _part;
    return part != null &&
        part.isLastOfChapter &&
        _index == part.pages.length - 1 &&
        (part.key == _end || !book.hasTextAfter(part.key.chapter));
  }

  /// The line of the table of contents that the page shown belongs to.
  ContentsEntry? get heading => switch (page.value) {
    null => null,
    // A heading in the middle of the page counts already.
    final page => headingAt((chapter: _place.chapter, offset: max(page.start, page.end - 1))),
  };

  ContentsEntry? headingAt(BookPlace place) {
    ContentsEntry? found;
    for (final entry in book.contents) {
      if (entry.chapter < place.chapter || entry.chapter == place.chapter && _isBefore(entry, place.offset)) {
        found = entry;
      }
    }
    return found;
  }

  /// Where a heading is within a file is only known once that file was read.
  bool _isBefore(ContentsEntry entry, int offset) {
    if (entry.anchor == null) {
      return true;
    }

    final chapter = _known[entry.chapter];
    return chapter != null && (chapter.anchors[entry.anchor] ?? 0) <= offset;
  }

  /// Throws [BookException] when there is nothing to read in the whole book, and when the server is away.
  Future<void> open(BookPlace place) => _open(place.chapter, (_) => place.offset);

  Future<void> openEntry(ContentsEntry entry) => _open(entry.chapter, (chapter) => chapter.anchors[entry.anchor] ?? 0);

  Future<void> _open(int chapterIndex, int Function(BookChapter chapter) locate) async {
    final attempt = ++_attempt;
    _isTurning = false;
    final chapter = await _getChapter(chapterIndex);
    final place = (chapter: chapterIndex, offset: locate(chapter));
    final parts = chapter.parts;
    final part = parts.lastIndexWhere((blocks) => (blocks.firstOrNull?.start ?? 0) <= place.offset);
    final found =
        await _find((chapter: place.chapter, part: max(0, part)), direction: 1) ??
        await _find((chapter: place.chapter, part: max(0, part)), direction: -1);
    if (attempt != _attempt) {
      return;
    }

    if (found == null) {
      throw const BookException(BookProblem.damaged, 'The book has no text');
    }

    // Looking for text may have led to another place than the one asked for.
    final isThere = found.key.chapter == place.chapter;
    final index = isThere ? found.pages.lastIndexWhere((page) => page.start <= place.offset) : 0;
    _show(found, max(0, index), place: isThere && index >= 0 ? place : null);
  }

  /// Turns a page forward with 1 and back with -1. Returns false at either end of the book, and throws
  /// when the server is away. A press that comes while a page is still on its way does nothing.
  Future<bool> turn(int direction) async {
    final part = _part;
    if (part == null || _isTurning) {
      return true;
    }

    final index = _index + direction;
    if (index >= 0 && index < part.pages.length) {
      _show(part, index);
      return true;
    }

    final attempt = ++_attempt;
    _isTurning = true;
    try {
      final found = await _findBeside(part, direction);
      if (attempt != _attempt) {
        return true;
      }

      if (found != null) {
        _show(found, direction > 0 ? 0 : found.pages.length - 1);
      }
      return found != null;
    } finally {
      if (attempt == _attempt) {
        _isTurning = false;
      }
    }
  }

  /// The page after this one with 1 and before it with -1, and where that is, for a finger that pulls it in. Null at either
  /// end, and for as long as it is not laid out.
  ({P page, BookPlace place})? peek(int direction) {
    final part = _part;
    if (part == null) {
      return null;
    }

    final index = _index + direction;
    final isInside = index >= 0 && index < part.pages.length;
    final there = isInside ? part : _ready[direction];
    if (there == null) {
      return null;
    }

    final page = isInside ? part.pages[index] : (direction > 0 ? there.pages.first : there.pages.last);
    return (page: page, place: (chapter: there.key.chapter, offset: page.start));
  }

  /// Whether there may be a page there.
  bool hasMore(int direction) {
    final part = _part;
    return part != null && (direction > 0 ? !isAtEnd : _index > 0 || _beside(part, direction) != null);
  }

  /// Lays everything out anew, at the same place in the text.
  Future<void> remake(PageMaker<P> make) {
    _make = make;
    _parts.clear();
    _ready.clear();
    return open(_place);
  }

  void _show(_Part<P> part, int index, {BookPlace? place}) {
    if (part != _part) {
      _ready.clear();
    }
    _part = part;
    _index = index;
    final shown = part.pages[index];
    _place = place ?? (chapter: part.key.chapter, offset: shown.start);
    page.value = shown;
    _prepare(part, index);
  }

  /// Has what comes next ready before someone gets there.
  void _prepare(_Part<P> part, int index) {
    for (final (isNear, direction) in [(index >= part.pages.length - 2, 1), (index <= 1, -1)]) {
      if (isNear) {
        // Turning to it tries again, and says what went wrong.
        unawaited(
          _findBeside(part, direction).then<void>((found) => _keepReady(part, direction, found), onError: (_, _) {}),
        );
      }
    }
  }

  void _keepReady(_Part<P> part, int direction, _Part<P>? found) {
    if (part == _part && found != null) {
      _ready[direction] = found;
    }
  }

  /// The part before or after this one. Minus one stands for the last one of a chapter.
  _PartKey? _beside(_Part<P> part, int direction) {
    final (:chapter, part: index) = part.key;
    if (direction > 0 && !part.isLastOfChapter) {
      return (chapter: chapter, part: index + 1);
    }

    if (direction < 0 && index > 0) {
      return (chapter: chapter, part: index - 1);
    }

    final next = chapter + direction;
    return next < 0 || next >= book.chapterCount ? null : (chapter: next, part: direction > 0 ? 0 : _last);
  }

  static const _last = -1;

  Future<_Part<P>?> _findBeside(_Part<P> part, int direction) async {
    final next = _beside(part, direction);
    final found = next == null ? null : await _find(next, direction: direction);
    if (found == null && direction > 0) {
      _end = part.key;
    }
    return found;
  }

  /// The first part with something in it, from [start] on.
  Future<_Part<P>?> _find(_PartKey start, {required int direction}) async {
    _PartKey? key = start;
    while (key != null) {
      final part = await _getPart(key);
      if (part.pages.isNotEmpty) {
        return part;
      }

      key = _beside(part, direction);
    }
    return null;
  }

  Future<_Part<P>> _getPart(_PartKey wanted) async {
    final chapter = await _getChapter(wanted.chapter);
    final parts = chapter.parts;
    final index = wanted.part == _last ? parts.length - 1 : wanted.part;
    final key = (chapter: wanted.chapter, part: index);
    return _keep(
      _parts,
      key,
      limit: _partsKept,
      make: () async => _Part(
        key: key,
        isLastOfChapter: index == parts.length - 1,
        pages: await _make(parts[index], isRightToLeft: chapter.isRightToLeft ?? book.isTextRightToLeft),
      ),
    );
  }

  Future<BookChapter> _getChapter(int index) => _keep(
    _chapters,
    index,
    limit: _chaptersKept,
    make: () async => _known[index] = await book.getChapter(index),
    onForget: _known.remove,
  );

  /// Remembers what was used last. What failed is not kept, so that it can be tried again.
  static Future<V> _keep<K, V>(
    Map<K, Future<V>> kept,
    K key, {
    required int limit,
    required Future<V> Function() make,
    void Function(K key)? onForget,
  }) {
    final value = kept.remove(key) ?? make();
    kept[key] = value;
    if (kept.length > limit) {
      final oldest = kept.keys.first;
      unawaited(kept.remove(oldest));
      onForget?.call(oldest);
    }
    unawaited(
      value.then<void>(
        (_) {},
        onError: (_, _) {
          if (kept[key] == value) {
            unawaited(kept.remove(key));
          }
        },
      ),
    );
    return value;
  }
}
