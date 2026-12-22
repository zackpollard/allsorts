import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:core/core.dart';

/// Packs [files], whose contents are texts or bytes, the way books are packed.
Uint8List newZip(
  Map<String, Object> files, {
  bool isDeflated = true,
  bool isLocked = false,
  List<int> before = const [],
  int method = 8,
}) {
  final result = BytesBuilder()..add(before);
  final index = BytesBuilder();
  for (final MapEntry(key: name, value: content) in files.entries) {
    final bytes = content is String ? utf8.encode(content) : content as List<int>;
    final packed = isDeflated ? ZLibCodec(raw: true).encode(bytes) : bytes;
    final title = utf8.encode(name);
    // The same numbers stand in front of the file and in the index.
    final facts = _numbers([
      (2, isLocked ? 1 : 0),
      (2, isDeflated ? method : 0),
      (4, 0),
      (4, 0),
      (4, packed.length),
      (4, bytes.length),
      (2, title.length),
      (2, 0),
    ]);
    index
      ..add(_numbers([(4, 0x02014b50), (2, 20), (2, 20)]))
      ..add(facts)
      ..add(_numbers([(2, 0), (2, 0), (2, 0), (4, 0), (4, result.length - before.length)]))
      ..add(title);
    result
      ..add(_numbers([(4, 0x04034b50), (2, 20)]))
      ..add(facts)
      ..add(title)
      ..add(packed);
  }
  final start = result.length - before.length;
  final directory = index.takeBytes();
  result
    ..add(directory)
    ..add(
      _numbers([
        (4, 0x06054b50),
        (4, 0),
        (2, files.length),
        (2, files.length),
        (4, directory.length),
        (4, start),
        (2, 0),
      ]),
    );
  return result.takeBytes();
}

/// Makes one of the files in an archive impossible to find where the index says it is.
void breakFile(Uint8List archive, String name) {
  // The name stands in front of the file and again in the index.
  final places = name.allMatches(latin1.decode(archive)).map((match) => match.start - 30);
  archive[places.firstWhere((place) => place >= 0 && archive[place] == 0x50 && archive[place + 2] == 3)] = 0;
}

/// Numbers as (bytes, value), smallest byte first.
Uint8List _numbers(List<(int, int)> numbers) {
  final result = BytesBuilder();
  for (final (size, value) in numbers) {
    for (var byte = 0; byte < size; byte++) {
      result.addByte(value >> byte * 8 & 0xff);
    }
  }
  return result.takeBytes();
}

/// A small novel: two chapters with a table of contents, a picture and a style sheet.
Map<String, Object> newNovel({Map<String, Object> extra = const {}}) => {
  'mimetype': 'application/epub+zip',
  'META-INF/container.xml': '<container><rootfiles><rootfile full-path="OEBPS/book.opf"/></rootfiles></container>',
  'OEBPS/book.opf': '''
<package>
  <metadata><dc:title>The Salt Road</dc:title><dc:language>en</dc:language></metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>
    <item id="css" href="style.css" media-type="text/css"/>
    <item id="one" href="text/one.xhtml" media-type="application/xhtml+xml"/>
    <item id="two" href="text/two.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="one"/><itemref idref="two"/><itemref idref="missing"/></spine>
</package>''',
  'OEBPS/nav.xhtml': '''
<nav epub:type="toc"><ol>
  <li><a href="text/one.xhtml">One</a><ol><li><a href="text/one.xhtml#middle">Middle</a></li></ol></li>
  <li><a href="text/two.xhtml">Two</a></li>
</ol></nav>''',
  'OEBPS/style.css': '.said { font-style: italic }',
  'OEBPS/text/one.xhtml':
      '<html><body><h1>One</h1><p>It began.</p><p id="middle" class="said">Go on.</p>'
      '<img src="../sea.png" alt="The sea"/></body></html>',
  'OEBPS/text/two.xhtml': '<html><body><h1>Two</h1><p>It ended.</p></body></html>',
  'OEBPS/sea.png': newPicture(600, 400),
  ...extra,
};

/// The start of a picture's file, which says how large it is.
Uint8List newPicture(int width, int height) => Uint8List.fromList([
  ...[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52],
  ...[
    for (final side in [width, height]) ...[side >> 24 & 0xff, side >> 16 & 0xff, side >> 8 & 0xff, side & 0xff],
  ],
]);

class MemorySource implements ByteSource {
  const MemorySource(this.bytes);

  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Future<Uint8List> read(int start, int end) async => start < 0 || end < start || end > length
      ? throw const BookException(BookProblem.damaged, 'Past the end')
      : Uint8List.sublistView(bytes, start, end);
}

/// Serves files by the end of their address, and remembers which parts were asked for.
class FakeFiles implements FileReader {
  FakeFiles(this.files, {this.isWhole = false});

  final Map<String, Uint8List> files;

  /// Always answers with the whole file, as some servers in between do.
  final bool isWhole;
  final reads = <(int, int)>[];
  Exception? failure;

  @override
  Future<FilePart> read(Uri uri, {required String authorization, required int start, required int end}) async {
    if (failure case final Exception error) {
      throw error;
    }

    reads.add((start, end));
    final bytes = files.entries.firstWhere((file) => uri.path.contains(file.key)).value;
    return isWhole
        ? FilePart(bytes: bytes, start: 0, total: bytes.length)
        : FilePart(
            bytes: Uint8List.sublistView(bytes, start, end.clamp(start, bytes.length)),
            start: start,
            total: bytes.length,
          );
  }
}

String newChapter(int length) => '<html><body><p>${'a' * length}</p></body></html>';

/// A book whose chapters have these many characters.
Map<String, Object> newBookOf(List<int> lengths) => newNovel(
  extra: {
    'OEBPS/book.opf':
        '<package><manifest>'
        '${[for (final (index, _) in lengths.indexed) '<item id="c$index" href="c$index.html" media-type="text/html"/>'].join()}'
        '</manifest><spine>'
        '${[for (final (index, _) in lengths.indexed) '<itemref idref="c$index"/>'].join()}'
        '</spine></package>',
    for (final (index, length) in lengths.indexed) 'OEBPS/c$index.html': newChapter(length),
  },
);

Future<Epub> openEpub(Map<String, Object> files) async => Epub.open(await ZipArchive.open(MemorySource(newZip(files))));

Future<Comic> openComic(Map<String, Object> files) async =>
    Comic.open(await ZipArchive.open(MemorySource(newZip(files))));
