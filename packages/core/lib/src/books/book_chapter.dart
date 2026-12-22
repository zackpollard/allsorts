import 'dart:math';
import 'dart:typed_data';

import 'book_style.dart';
import 'markup.dart';

/// A piece of text that looks the same throughout.
class TextRun {
  const TextRun(this.text, {this.isItalic = false, this.isBold = false, this.isSmall = false});

  final String text;
  final bool isItalic;
  final bool isBold;

  /// Marks of notes and the like, which stand above or below the line.
  final bool isSmall;
}

/// One thing under another on the pages of a chapter.
sealed class BookBlock {
  const BookBlock({required this.start});

  /// How much of the chapter comes before it, in characters.
  final int start;

  int get length;

  int get end => start + length;
}

class TextBlock extends BookBlock {
  const TextBlock({
    required super.start,
    required this.runs,
    this.heading = 0,
    this.indent = 0,
    this.marker,
    this.placement = TextPlacement.start,
    this.isContinued = false,
  });

  final List<TextRun> runs;

  /// From 1 for a title to 6, or 0 for running text.
  final int heading;

  /// How many quotes or lists it is inside.
  final int indent;

  /// What stands before an item in a list, such as `3.`
  final String? marker;
  final TextPlacement placement;

  /// Carries on from the block before it, which was too long to handle in one go.
  final bool isContinued;

  @override
  int get length => runs.fold(0, (sum, run) => sum + run.text.length);

  String get text => runs.map((run) => run.text).join();
}

class PictureBlock extends BookBlock {
  const PictureBlock({required super.start, required this.path, this.description = ''});

  /// Where in the book's archive it is.
  final String path;
  final String description;

  /// Counts as one character, so that books of nothing but pictures have places in them too.
  @override
  int get length => 1;
}

/// A line or a gap between two scenes.
class RuleBlock extends BookBlock {
  const RuleBlock({required super.start});

  @override
  int get length => 0;
}

/// One file of a book, ready to be laid out.
class BookChapter {
  const BookChapter({required this.blocks, required this.anchors, required this.length, this.isRightToLeft});

  final List<BookBlock> blocks;

  /// Where the places are that a table of contents points to.
  final Map<String, int> anchors;
  final int length;

  /// Null when the file does not say.
  final bool? isRightToLeft;

  /// Splits what would take a TV too long to lay out at once, at a heading where there is one.
  List<List<BookBlock>> get parts {
    final parts = <List<BookBlock>>[];
    var part = <BookBlock>[];
    var pictures = 0;
    for (final block in blocks) {
      final size = part.isEmpty ? 0 : block.start - part.first.start;
      final isHeading = block is TextBlock && block.heading > 0;
      final isPicture = block is PictureBlock;
      final isFull = size > _partLength || isPicture && pictures == _partPictures;
      if (isFull || isHeading && size > _partLength ~/ 2) {
        parts.add(part);
        part = [];
        pictures = 0;
      }
      part.add(block);
      pictures += isPicture ? 1 : 0;
    }
    return [...parts, if (part.isNotEmpty || parts.isEmpty) part];
  }

  static const _partLength = 40000;

  /// The size of each has to be fetched before the first page can be laid out.
  static const _partPictures = 20;
}

/// Turns one file of a book into blocks. [path] is where it is, because pictures are named from there.
BookChapter readChapter(MarkupElement document, {required String path, BookStyle? style}) =>
    _ChapterReader(path, style ?? BookStyle()).read(document);

/// Follows [reference] from the file at [base], as links between the files of a book do.
({String path, String? anchor}) resolveReference(String base, String reference) {
  final hash = reference.indexOf('#');
  final anchor = hash < 0 ? null : _decode(reference.substring(hash + 1));
  final target = _decode(hash < 0 ? reference : reference.substring(0, hash));
  if (target.isEmpty) {
    return (path: base, anchor: anchor);
  }

  final parts = target.startsWith('/') ? <String>[] : (base.split('/')..removeLast());
  for (final part in target.split('/')) {
    switch (part) {
      case '' || '.':
        break;
      case '..':
        if (parts.isNotEmpty) {
          parts.removeLast();
        }
      case _:
        parts.add(part);
    }
  }
  return (path: parts.join('/'), anchor: anchor);
}

final _escapes = RegExp('(?:%[0-9a-fA-F]{2})+');

/// Old tools escape the bytes of old encodings, and only some of the letters.
String _decode(String text) => text.replaceAllMapped(
  _escapes,
  (match) =>
      decodeText(Uint8List.fromList([for (final byte in match[0]!.split('%').skip(1)) int.parse(byte, radix: 16)])),
);

/// How text looks where the reader is, handed down from tag to tag.
class _Look {
  const _Look({
    this.isItalic = false,
    this.isBold = false,
    this.isSmall = false,
    this.isPreformatted = false,
    this.heading = 0,
    this.indent = 0,
    this.placement = TextPlacement.start,
  });

  final bool isItalic;
  final bool isBold;
  final bool isSmall;
  final bool isPreformatted;
  final int heading;
  final int indent;
  final TextPlacement placement;

  _Look copyWith({
    bool? isItalic,
    bool? isBold,
    bool? isSmall,
    bool? isPreformatted,
    int? heading,
    int? indent,
    TextPlacement? placement,
  }) => _Look(
    isItalic: isItalic ?? this.isItalic,
    isBold: isBold ?? this.isBold,
    isSmall: isSmall ?? this.isSmall,
    isPreformatted: isPreformatted ?? this.isPreformatted,
    heading: heading ?? this.heading,
    indent: indent ?? this.indent,
    placement: placement ?? this.placement,
  );
}

class _ChapterReader {
  _ChapterReader(this._path, this._style);

  static const _longest = 4000;
  static const _skipped = {
    'head', 'script', 'style', 'template', 'noscript', 'rt', 'rp', 'audio', 'video', 'iframe', 'math', 'button', //
    'select', 'input', 'textarea',
  };
  static const _blocks = {
    'p',
    'div',
    'section',
    'article',
    'header',
    'footer',
    'aside',
    'main',
    'figure',
    'figcaption',
    'blockquote',
    'ul', //
    'ol', 'li', 'dl', 'dt', 'dd', 'table', 'caption', 'tr', 'pre', 'address', 'form', 'nav', 'center', 'body', 'h1',
    'h2', 'h3', 'h4', 'h5', 'h6', 'fieldset', 'details', 'summary',
  };
  static final _spaces = RegExp('[ \t\r\n\f]+');

  final String _path;
  final BookStyle _style;
  final _result = <BookBlock>[];
  final _anchors = <String, int>{};
  final _runs = <TextRun>[];
  int _length = 0;
  int _pending = 0;
  _Look _blockLook = const _Look();
  String? _marker;

  /// The text so far ends in a space, or there is none yet.
  bool _isAfterSpace = true;

  BookChapter read(MarkupElement document) {
    final body = document.first('body') ?? document;
    _readChildren(body, _lookOf(body, const _Look()) ?? const _Look());
    _finish();
    final direction = body.attributes['dir'] ?? document.first('html')?.attributes['dir'];
    return BookChapter(
      blocks: _result,
      anchors: _anchors,
      length: _length,
      isRightToLeft: direction == null ? null : direction.toLowerCase() == 'rtl',
    );
  }

  void _readChildren(MarkupElement element, _Look look, {int? firstNumber}) {
    var number = firstNumber;
    for (final child in element.children) {
      switch (child) {
        case MarkupText(:final text):
          _write(text, look);
        case MarkupElement(name: 'li') when number != null:
          _readElement(child, look, marker: '${int.tryParse(child.attributes['value'] ?? '') ?? number}.');
          number++;
        case MarkupElement():
          _readElement(child, look);
      }
    }
  }

  void _readElement(MarkupElement element, _Look outer, {String? marker}) {
    final name = element.name;
    if (element.attributes['id'] ?? element.attributes['name'] case final String id when name != 'meta') {
      _anchors.putIfAbsent(id, () => _length + _pending);
    }
    final isPageNumber = element.attributes['type'] == 'pagebreak' || element.attributes['role'] == 'doc-pagebreak';
    final look = _lookOf(element, outer);
    if (look == null || isPageNumber || _skipped.contains(name)) {
      return;
    }

    switch (name) {
      case 'br':
        _isAfterSpace = true;
        if (_runs.isNotEmpty) {
          _add('\n', look);
        }
      case 'hr':
        _finish();
        _result.add(RuleBlock(start: _length));
      case 'img' || 'image':
        _addPicture(element.attributes['src'] ?? element.attributes['href'], element.attributes['alt'] ?? '');
      case 'svg':
        element.all({'image'}).forEach((image) => _readElement(image, look));
      case 'td' || 'th':
        if (_runs.isNotEmpty) {
          _add('\u2003', look);
          _isAfterSpace = true;
        }
        _readChildren(element, look);
      case _ when _blocks.contains(name):
        _finish();
        _blockLook = look;
        _marker = name == 'li' ? marker ?? '\u2022' : _marker;
        _readChildren(
          element,
          look,
          firstNumber: name == 'ol' ? int.tryParse(element.attributes['start'] ?? '') ?? 1 : null,
        );
        _finish();
        _blockLook = outer;
        _marker = name == 'li' ? null : _marker;
      case _:
        _readChildren(element, look);
    }
  }

  /// Null when the element is not meant to be seen.
  _Look? _lookOf(MarkupElement element, _Look outer) {
    final hint = _style.of(element.name, classes: element.attributes['class'], inline: element.attributes['style']);
    if (hint.isHidden ?? element.attributes.containsKey('hidden')) {
      return null;
    }

    final own = switch (element.name) {
      'i' || 'em' || 'cite' || 'dfn' || 'var' => outer.copyWith(isItalic: true),
      'b' || 'strong' || 'th' || 'dt' => outer.copyWith(isBold: true),
      'sup' || 'sub' => outer.copyWith(isSmall: true),
      'pre' => outer.copyWith(isPreformatted: true),
      'center' => outer.copyWith(placement: TextPlacement.centre),
      'blockquote' || 'li' || 'dd' => outer.copyWith(indent: outer.indent + 1),
      'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => outer.copyWith(heading: int.parse(element.name[1])),
      _ => outer,
    };
    return own.copyWith(isItalic: hint.isItalic, isBold: hint.isBold, placement: hint.placement);
  }

  void _write(String text, _Look look) {
    if (look.isPreformatted) {
      final lines = text.replaceAll('\r\n', '\n').replaceAll('\t', '    ');
      _add(_runs.isEmpty && lines.startsWith('\n') ? lines.substring(1) : lines, look);
      return;
    }

    var tidy = text.replaceAll(_spaces, ' ');
    if (_isAfterSpace && tidy.startsWith(' ')) {
      tidy = tidy.substring(1);
    }
    if (tidy.isNotEmpty) {
      _isAfterSpace = tidy.endsWith(' ');
      _add(tidy, look);
    }
  }

  void _add(String text, _Look look) {
    // Text beside a block, rather than in one, takes the look of its surroundings.
    if (_runs.isEmpty) {
      _blockLook = _blockLook.copyWith(placement: look.placement);
    }
    _runs.add(TextRun(text, isItalic: look.isItalic, isBold: look.isBold, isSmall: look.isSmall));
    _pending += text.length;
  }

  void _addPicture(String? source, String description) {
    if (source == null || source.isEmpty || source.startsWith('data:')) {
      return;
    }

    _finish();
    _result.add(
      PictureBlock(start: _length, path: resolveReference(_path, source).path, description: description.trim()),
    );
    _length++;
  }

  /// Ends the paragraph being read, if there is one.
  void _finish() {
    final runs = _trimEnd(_runs);
    _runs.clear();
    _pending = 0;
    _isAfterSpace = true;
    var isContinued = false;
    for (final piece in _cut(runs)) {
      final block = TextBlock(
        start: _length,
        runs: piece,
        heading: _blockLook.heading,
        indent: _blockLook.indent,
        marker: isContinued ? null : _marker,
        placement: _blockLook.placement,
        isContinued: isContinued,
      );
      _result.add(block);
      _length += block.length;
      isContinued = true;
      _marker = null;
    }
  }

  static List<TextRun> _trimEnd(List<TextRun> runs) {
    final result = [...runs];
    while (result.isNotEmpty) {
      final last = result.removeLast();
      final text = last.text.trimRight();
      if (text.isNotEmpty) {
        result.add(TextRun(text, isItalic: last.isItalic, isBold: last.isBold, isSmall: last.isSmall));
        break;
      }
    }
    return result;
  }

  /// Some books are one endless paragraph. Cuts it between words into pieces that are quick to lay out.
  static Iterable<List<TextRun>> _cut(List<TextRun> runs) sync* {
    var piece = <TextRun>[];
    var room = _longest;
    for (final run in runs) {
      var text = run.text;
      TextRun part(String text) => TextRun(text, isItalic: run.isItalic, isBold: run.isBold, isSmall: run.isSmall);
      while (text.length > room) {
        final space = max(text.lastIndexOf(' ', room), text.lastIndexOf('\n', room));
        final end = space > 0 ? space + 1 : (piece.isEmpty ? _wholeCharacter(text, room) : 0);
        if (end > 0) {
          piece.add(part(text.substring(0, end)));
        }
        yield piece;
        piece = [];
        room = _longest;
        text = text.substring(end);
      }
      if (text.isNotEmpty) {
        piece.add(part(text));
        room -= text.length;
      }
    }
    if (piece.isNotEmpty) {
      yield piece;
    }
  }

  /// Never cuts between the two halves of a rare character.
  static int _wholeCharacter(String text, int end) =>
      end < text.length && text.codeUnitAt(end) & 0xFC00 == 0xDC00 ? end - 1 : end;
}
