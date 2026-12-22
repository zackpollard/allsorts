import 'dart:typed_data';

import 'book_exception.dart';
import 'markup.dart';
import 'picture_size.dart';
import 'zip_archive.dart';

/// A book of drawn pages, one picture each.
class Comic {
  Comic._(this._archive, this._pages, {required this.isRightToLeft});

  static const _pictures = {'jpg', 'jpeg', 'jpe', 'jif', 'jfif', 'jfi', 'png', 'gif', 'bmp', 'dib', 'webp'};
  static const _facts = 'comicinfo.xml';
  static const _stripRatio = 3;

  final ZipArchive _archive;
  final List<ZipEntry> _pages;
  final _sizes = <int, Future<PictureSize?>>{};

  /// The comic itself says that it is read from right to left, as in Japan.
  final bool isRightToLeft;

  int get pageCount => _pages.length;

  static Future<Comic> open(ZipArchive archive) async {
    final pages = [
      for (final entry in archive.entries)
        if (_isPage(entry)) (entry: entry, key: naturalKey(entry.name)),
    ]..sort((a, b) => a.key.compareTo(b.key));
    if (pages.isEmpty) {
      final problem = archive.entries.isEmpty ? BookProblem.damaged : BookProblem.unsupported;
      throw BookException(problem, 'None of ${archive.entries.length} files is a page');
    }

    final problem = pages.first.entry.problem;
    if (problem != null && pages.every((page) => page.entry.problem != null)) {
      throw BookException(problem, 'None of ${pages.length} pages can be unpacked');
    }

    return Comic._(archive, [for (final page in pages) page.entry], isRightToLeft: await _readDirection(archive));
  }

  Future<Uint8List> getPage(int index) => _archive.read(_pages[index]);

  /// Which pages to show together from [index] on: two, unless one of them stands alone, as the cover does.
  Future<List<int>> getSpread(int index) async {
    final next = index + 1;
    final isAlone = index == 0 || next >= pageCount || await _standsAlone(index) || await _standsAlone(next);
    return [index, if (!isAlone) next];
  }

  /// The first page of the spread before [index].
  Future<int> getSpreadBefore(int index) async {
    final start = index - 2;
    return start > 0 && (await getSpread(start)).length > 1 ? start : (index - 1).clamp(0, pageCount);
  }

  /// Null when the file does not say, or cannot be fetched now.
  Future<PictureSize?> getSize(int index) => _sizes[index] ??= _measure(index);

  /// A page that already shows two, a long strip, or one that cannot be read.
  Future<bool> _standsAlone(int index) async {
    final size = await getSize(index);
    return size == null || size.width > size.height || isStrip(size);
  }

  /// Many panels under each other, made to be scrolled on a phone.
  static bool isStrip(PictureSize size) => size.height > size.width * _stripRatio;

  Future<PictureSize?> _measure(int index) async {
    try {
      return await measurePicture(_archive, _pages[index]);
    } on Exception {
      // The network may be back for the next try.
      _sizes.remove(index);
      return null;
    }
  }

  /// Leaves out the hidden files that Macs add, which have the names of the pages.
  static bool _isPage(ZipEntry entry) {
    final path = entry.name.split('/');
    final isHidden = path.last.startsWith('.') || path.contains('__MACOSX');
    return !isHidden && _pictures.contains(path.last.split('.').last.toLowerCase());
  }

  static Future<bool> _readDirection(ZipArchive archive) async {
    final entry = archive.entries.where((entry) => entry.name.toLowerCase().split('/').last == _facts).firstOrNull;
    if (entry == null) {
      return false;
    }

    try {
      final facts = parseMarkup(decodeText(await archive.read(entry)));
      return facts.first('manga')?.text.toLowerCase() == 'yesandrighttoleft';
    } on BookException {
      return false;
    }
  }
}

final _digits = RegExp('[0-9]+');

/// Sorts names the way people number them: `page 2` before `page 10`.
String naturalKey(String name) =>
    name.toLowerCase().replaceAllMapped(_digits, (match) => match[0]!.padLeft(_longestNumber, '0'));

const _longestNumber = 12;
