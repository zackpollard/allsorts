import 'dart:typed_data';

import '../background.dart';
import 'book_chapter.dart';
import 'book_exception.dart';
import 'book_style.dart';
import 'markup.dart';
import 'picture_size.dart';
import 'zip_archive.dart';

/// A line in a table of contents.
class ContentsEntry {
  const ContentsEntry({required this.label, required this.depth, required this.chapter, this.anchor});

  final String label;

  /// How far it is indented.
  final int depth;
  final int chapter;
  final String? anchor;
}

/// A place in a book: a file of it, and how many characters into that.
typedef BookPlace = ({int chapter, int offset});

/// A book of text. Reads its files as they are needed.
class Epub {
  Epub._({
    required ZipArchive archive,
    required this.title,
    required this.isRightToLeft,
    required this.isTextRightToLeft,
    required this.contents,
    required List<ZipEntry> chapters,
    required BookStyle style,
    required List<int> lengths,
  }) : _archive = archive,
       _chapters = chapters,
       _style = style,
       _lengths = lengths;

  static const _container = 'META-INF/container.xml';
  static const _encryption = 'META-INF/encryption.xml';
  static const _pages = {'application/xhtml+xml', 'text/html', 'application/xml', 'text/xml'};
  static const _measuredTogether = 1024 * 1024;

  final ZipArchive _archive;
  final String? title;

  /// The pages go from right to left, as in Arabic, Hebrew and many Japanese books.
  final bool isRightToLeft;

  /// The lines do as well, unless a chapter says otherwise. Those of a Japanese book do not.
  final bool isTextRightToLeft;
  final List<ContentsEntry> contents;
  final List<ZipEntry> _chapters;
  final BookStyle _style;
  final List<int> _lengths;

  int get chapterCount => _chapters.length;

  static Future<Epub> open(ZipArchive archive) async {
    final package = await _readPackage(archive);
    final chapters = [
      for (final path in package.spine)
        if (archive.find(path) case final ZipEntry entry) entry,
    ];
    if (chapters.isEmpty) {
      throw const BookException(BookProblem.damaged, 'The book has no pages');
    }

    await _checkLocks(archive, {...chapters.map((chapter) => chapter.name)});
    final style = await _readStyle(archive, package.styles);
    return Epub._(
      archive: archive,
      title: package.title,
      isRightToLeft: package.isRightToLeft,
      isTextRightToLeft: package.isTextRightToLeft,
      contents: await _readContents(archive, package, chapters),
      chapters: chapters,
      style: style,
      lengths: await _measure(archive, chapters, style),
    );
  }

  bool hasTextAfter(int chapter) => _lengths.skip(chapter + 1).any((length) => length > 0);

  Future<BookChapter> getChapter(int index) async {
    final entry = _chapters[index];
    final packed = await _readPacked(_archive, entry);
    final style = _style;
    return runHeavy(packed.bytes.length, () => _read(packed, entry.name, style));
  }

  Future<Uint8List> getPicture(String path) async {
    final entry = _archive.find(path);
    if (entry == null) {
      throw BookException(BookProblem.damaged, '$path is missing');
    }

    return _archive.read(entry);
  }

  /// Null when it cannot be found out.
  Future<PictureSize?> getPictureSize(String path) async {
    final entry = _archive.find(path);
    return entry == null ? null : await measurePicture(_archive, entry);
  }

  /// How much of the book lies before a place, from 0 to 1.
  ///
  /// Counted as the official app does, in steps of 1024 characters that start anew in every file, so that
  /// a book can be carried on there.
  double progressAt(BookPlace place) {
    final before = _lengths.take(place.chapter).fold(0, (sum, length) => sum + _steps(length));
    return _allSteps == 0 ? 0 : ((before + place.offset / _step) / _allSteps).clamp(0, 1);
  }

  BookPlace placeAt(double progress) {
    var left = progress.clamp(0, 1) * _allSteps;
    for (final (chapter, length) in _lengths.indexed) {
      final steps = _steps(length);
      if (left < steps) {
        return (chapter: chapter, offset: (left * _step).floor().clamp(0, length));
      }

      left -= steps;
    }
    return (chapter: _lengths.length - 1, offset: _lengths.last);
  }

  static const _step = 1024;

  late final int _allSteps = _lengths.fold(0, (sum, length) => sum + _steps(length));

  static int _steps(int length) => length == 0 ? 0 : length ~/ _step + 1;

  /// A file that is broken counts as empty, so that the rest of the book can be read.
  static Future<PackedEntry> _readPacked(ZipArchive archive, ZipEntry chapter) async {
    try {
      return await archive.readPacked(chapter);
    } on BookException catch (error) {
      if (error.problem == BookProblem.damaged) {
        return PackedEntry(bytes: Uint8List(0), isDeflated: false);
      }
      rethrow;
    }
  }

  static BookChapter _read(PackedEntry packed, String path, BookStyle style) => readChapter(
    parseMarkup(decodeText(packed.unpack(limit: _chapterLimit))),
    path: path,
    style: style,
  );

  /// More text than this in one file is not a book.
  static const _chapterLimit = 24 * 1024 * 1024;

  /// The lengths say how far along a place is. Done for many files at once, away from the UI thread.
  static Future<List<int>> _measure(ZipArchive archive, List<ZipEntry> chapters, BookStyle style) async {
    final lengths = <int>[];
    var batch = <(PackedEntry, String)>[];
    var size = 0;
    Future<void> flush() async {
      final files = batch;
      lengths.addAll(await _measureBatch(files, style, size));
      batch = [];
      size = 0;
    }

    for (final chapter in chapters) {
      final packed = await _readPacked(archive, chapter);
      batch.add((packed, chapter.name));
      size += packed.bytes.length;
      if (size > _measuredTogether) {
        await flush();
      }
    }
    await flush();
    return lengths;
  }

  static Future<List<int>> _measureBatch(List<(PackedEntry, String)> files, BookStyle style, int size) =>
      runHeavy(size, () => [for (final (packed, path) in files) _read(packed, path, style).length]);

  static Future<MarkupElement?> _readMarkup(ZipArchive archive, String path) async {
    final entry = archive.find(path);
    if (entry == null) {
      return null;
    }

    final packed = await archive.readPacked(entry);
    return runHeavy(packed.bytes.length, () => parseMarkup(decodeText(packed.unpack(limit: _chapterLimit))));
  }

  /// Null when it is broken as well, because the text can be read without it.
  static Future<MarkupElement?> _readExtra(ZipArchive archive, String path) async {
    try {
      return await _readMarkup(archive, path);
    } on BookException {
      return null;
    }
  }

  static Future<_Package> _readPackage(ZipArchive archive) async {
    final container = await _readExtra(archive, _container);
    final path =
        container?.first('rootfile')?.attributes['full-path'] ??
        archive.entries.where((entry) => entry.name.endsWith('.opf')).firstOrNull?.name;
    final document = path == null ? null : await _readMarkup(archive, path);
    if (document == null) {
      throw const BookException(BookProblem.damaged, 'The book does not say what is in it');
    }

    String? resolve(String? href) => href == null ? null : resolveReference(path!, href).path;
    final items = {
      for (final item in document.first('manifest')?.elements ?? const <MarkupElement>[])
        if (item.attributes case {'id': final String id}) id: item.attributes,
    };
    final spine = document.first('spine');
    final order = [
      for (final reference in spine?.elements ?? const <MarkupElement>[])
        if (items[reference.attributes['idref']] case final Map<String, String> item
            when _pages.contains(item['media-type']))
          ?resolve(item['href']),
    ];
    final language = document.first('language')?.text.toLowerCase().split('-').first ?? '';
    final isWrittenRightToLeft = _rightToLeft.contains(language);
    final isRightToLeft = switch (spine?.attributes['page-progression-direction']) {
      'rtl' => true,
      'ltr' => false,
      _ => isWrittenRightToLeft,
    };
    return _Package(
      title: document.first('title')?.text,
      isRightToLeft: isRightToLeft,
      isTextRightToLeft: _unknown.contains(language) ? isRightToLeft : isWrittenRightToLeft,
      spine: order,
      styles: [
        for (final item in items.values)
          if (item['media-type'] == 'text/css') ?resolve(item['href']),
      ],
      navigation: resolve(
        items.values.where((item) => item['properties']?.split(' ').contains('nav') ?? false).firstOrNull?['href'],
      ),
      index: resolve(
        (items[spine?.attributes['toc']] ??
            items.values.where((item) => item['media-type'] == 'application/x-dtbncx+xml').firstOrNull)?['href'],
      ),
    );
  }

  static const _rightToLeft = {'ar', 'he', 'fa', 'ur', 'yi'};

  /// What programs write that do not know the language.
  static const _unknown = {'', 'und'};

  /// Shops lock the text. Many books only scramble their fonts, which we do not use.
  static Future<void> _checkLocks(ZipArchive archive, Set<String> chapters) async {
    final list = await _readExtra(archive, _encryption);
    final locked = list
        ?.all({'cipherreference'})
        .map((reference) => resolveReference('', reference.attributes['uri'] ?? '').path);
    if (locked != null && locked.any(chapters.contains)) {
      throw const BookException(BookProblem.protected, 'The text is encrypted');
    }
  }

  static Future<BookStyle> _readStyle(ZipArchive archive, List<String> paths) async {
    final style = BookStyle();
    for (final path in paths) {
      final entry = archive.find(path);
      if (entry == null || entry.size >= _styleLimit) {
        continue;
      }

      try {
        style.add(decodeText(await archive.read(entry)));
      } on BookException {
        // The text can be read without it.
      }
    }
    return style;
  }

  static const _styleLimit = 512 * 1024;

  /// Newer books bring a page of links, older ones an index of its own kind. Some bring both.
  static Future<List<ContentsEntry>> _readContents(
    ZipArchive archive,
    _Package package,
    List<ZipEntry> chapters,
  ) async {
    final places = {for (final (index, chapter) in chapters.indexed) chapter.name.toLowerCase(): index};
    final entries = <ContentsEntry>[];
    void add(String base, String? label, String? href, int depth) {
      if (label == null || label.isEmpty || href == null || entries.length >= _contentsLimit) {
        return;
      }

      final target = resolveReference(base, href);
      if (places[target.path.toLowerCase()] case final int chapter) {
        entries.add(ContentsEntry(label: label, depth: depth, chapter: chapter, anchor: target.anchor));
      }
    }

    void addList(String base, MarkupElement list, int depth) {
      for (final item in list.elements.where((element) => element.name == 'li')) {
        // A heading without a link of its own leads to the first thing under it.
        final label = item.elements.where((element) => element.name == 'a' || element.name == 'span').firstOrNull;
        add(base, label?.text, (label?.name == 'a' ? label : item.first('a'))?.attributes['href'], depth);
        item.elements.where((element) => element.name == 'ol').forEach((inner) => addList(base, inner, depth + 1));
      }
    }

    void addPoints(String base, MarkupElement parent, int depth) {
      for (final point in parent.elements.where((element) => element.name == 'navpoint')) {
        final label = point.elements.where((element) => element.name == 'navlabel').firstOrNull;
        add(base, label?.text, point.first('content')?.attributes['src'], depth);
        addPoints(base, point, depth + 1);
      }
    }

    if (package.navigation case final String path) {
      final lists = (await _readExtra(archive, path))?.all({'nav'});
      final list = lists?.where((nav) => nav.attributes['type'] == 'toc').firstOrNull ?? lists?.firstOrNull;
      if (list?.first('ol') case final MarkupElement top) {
        addList(path, top, 0);
      }
    }
    if (package.index case final String path when entries.isEmpty) {
      if ((await _readExtra(archive, path))?.first('navmap') case final MarkupElement map) {
        addPoints(path, map, 0);
      }
    }
    return entries;
  }

  static const _contentsLimit = 5000;
}

class _Package {
  const _Package({
    required this.title,
    required this.isRightToLeft,
    required this.isTextRightToLeft,
    required this.spine,
    required this.styles,
    required this.navigation,
    required this.index,
  });

  final String? title;
  final bool isRightToLeft;
  final bool isTextRightToLeft;

  /// The files to read, in order.
  final List<String> spine;
  final List<String> styles;
  final String? navigation;
  final String? index;
}
