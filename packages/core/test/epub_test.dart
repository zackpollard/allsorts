import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'archives.dart';
import 'fakes.dart';

void main() {
  test('reads chapters, contents, pictures and style', () async {
    final sut = await openEpub(newNovel());

    final chapter = await sut.getChapter(0);

    expect(sut.title, 'The Salt Road');
    expect(sut.isRightToLeft, isFalse);
    expect(sut.chapterCount, 2);
    expect(sut.contents.map((entry) => (entry.label, entry.depth, entry.chapter, entry.anchor)), [
      ('One', 0, 0, null),
      ('Middle', 1, 0, 'middle'),
      ('Two', 0, 1, null),
    ]);
    expect(chapter.anchors['middle'], 12);
    expect((chapter.blocks[2] as TextBlock).runs.single.isItalic, isTrue);
    final picture = chapter.blocks.last as PictureBlock;
    expect((picture.path, picture.description), ('OEBPS/sea.png', 'The sea'));
    expect(await sut.getPictureSize(picture.path), (width: 600, height: 400));
    expect(await sut.getPicture(picture.path), newPicture(600, 400));
  });

  test('reads the index of older books', () async {
    final sut = await openEpub(
      newNovel(
        extra: {
          'OEBPS/nav.xhtml': '',
          'OEBPS/book.opf': '''
<opf:package><opf:manifest>
  <opf:item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
  <opf:item id="one" href="text/one.xhtml" media-type="application/xhtml+xml"/>
  <opf:item id="two" href="text/two.xhtml" media-type="application/xhtml+xml"/>
</opf:manifest><opf:spine toc="ncx"><opf:itemref idref="one"/><opf:itemref idref="two"/></opf:spine></opf:package>''',
          'OEBPS/toc.ncx': '''
<ncx><navMap>
  <navPoint><navLabel><text>One</text></navLabel><content src="text/one.xhtml"/>
    <navPoint><navLabel><text>Middle</text></navLabel><content src="text/one.xhtml#middle"/></navPoint></navPoint>
  <navPoint><navLabel><text>Gone</text></navLabel><content src="text/gone.xhtml"/></navPoint>
</navMap></ncx>''',
        },
      ),
    );

    expect(sut.contents.map((entry) => (entry.label, entry.depth, entry.anchor)), [
      ('One', 0, null),
      ('Middle', 1, 'middle'),
    ]);
  });

  test('finds the list of files without being told where it is', () async {
    final sut = await openEpub({...newNovel()}..remove('META-INF/container.xml'));

    expect(sut.chapterCount, 2);
  });

  for (final (language, direction, pages, letters) in [
    (null, null, false, false),
    ('en', null, false, false),
    ('he-IL', null, true, true),
    ('ar', 'ltr', false, true),
    // A novel from Japan goes from right to left, but its lines do not.
    ('ja', 'rtl', true, false),
    (null, 'rtl', true, true),
    ('und', 'rtl', true, true),
  ]) {
    test('knows which way a book in $language is read when its pages go $direction', () async {
      final sut = await openEpub(
        newNovel(
          extra: {
            'OEBPS/book.opf':
                '<package><metadata>${language == null ? '' : '<language>$language</language>'}</metadata>'
                '<manifest><item id="one" href="text/one.xhtml" media-type="text/html"/></manifest>'
                '<spine ${direction == null ? '' : 'page-progression-direction="$direction"'}><itemref idref="one"/></spine></package>',
          },
        ),
      );

      expect((sut.isRightToLeft, sut.isTextRightToLeft), (pages, letters));
    });
  }

  group('damaged and locked books', () {
    test('says when a shop has locked the text, but not when only fonts are', () async {
      String lock(String path) =>
          '<encryption><EncryptedData><CipherData><CipherReference URI="$path"/></CipherData></EncryptedData></encryption>';

      await expectLater(
        openEpub(newNovel(extra: {'META-INF/encryption.xml': lock('OEBPS/text/one.xhtml')})),
        throwsProblem(BookProblem.protected),
      );
      final sut = await openEpub(newNovel(extra: {'META-INF/encryption.xml': lock('OEBPS/fonts/a.otf')}));
      expect(sut.chapterCount, 2);
    });

    for (final (name, files) in [
      ('without a list of its files', <String, Object>{'mimetype': 'application/epub+zip'}),
      ('without pages', newNovel(extra: {'OEBPS/book.opf': '<package><spine/></package>'})),
    ]) {
      test('refuses a book $name', () async => expectLater(openEpub(files), throwsProblem(BookProblem.damaged)));
    }

    test('survives damage anywhere', () async {
      final whole = newZip(newNovel(), isDeflated: false);
      final random = Random(5);
      for (var round = 0; round < 1500; round++) {
        final bytes = Uint8List.fromList(whole);
        for (var i = 0; i < 1 + round % 20; i++) {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        try {
          final sut = await Epub.open(await ZipArchive.open(MemorySource(bytes)));
          for (var i = 0; i < sut.chapterCount; i++) {
            await sut.getChapter(i);
          }
        } on BookException {
          // The only thing it may throw.
        }
      }
    });

    test('reads on past a broken file', () async {
      final bytes = newZip(newNovel());
      breakFile(bytes, 'OEBPS/text/one.xhtml');
      final sut = await Epub.open(await ZipArchive.open(MemorySource(bytes)));

      expect((await sut.getChapter(0)).blocks, isEmpty);
      expect((await sut.getChapter(1)).blocks, isNotEmpty);
    });

    test('opens without its broken style sheet, contents and index', () async {
      final novel = newNovel();
      final opf = novel['OEBPS/book.opf']! as String;
      final bytes = newZip({
        ...novel,
        'OEBPS/book.opf': opf
            .replaceFirst('<item ', '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item ')
            .replaceFirst('<spine>', '<spine toc="ncx">'),
        'OEBPS/toc.ncx': '<ncx/>',
      });
      for (final name in ['META-INF/container.xml', 'OEBPS/style.css', 'OEBPS/nav.xhtml', 'OEBPS/toc.ncx']) {
        breakFile(bytes, name);
      }

      final sut = await Epub.open(await ZipArchive.open(MemorySource(bytes)));

      expect((await sut.getChapter(0)).blocks, isNotEmpty);
      expect(sut.chapterCount, 2);
      expect(sut.contents, isEmpty);
    });

    test('does not know the size of a picture that is missing or broken', () async {
      final bytes = newZip(newNovel());
      breakFile(bytes, 'OEBPS/sea.png');
      final sut = await Epub.open(await ZipArchive.open(MemorySource(bytes)));

      expect(await sut.getPictureSize('OEBPS/sea.png'), isNull);
      expect(await sut.getPictureSize('nowhere.png'), isNull);
      await expectLater(sut.getPicture('nowhere.png'), throwsProblem(BookProblem.damaged));
    });
  });

  test('measures a photo with a lot written in front of it', () async {
    // The facts of a picture come in pieces of at most 64 KB.
    final note = [0xff, 0xe2, 0xff, 0xff, ...Uint8List(0xfffd)];
    final photo = [0xff, 0xd8, ...note, ...note, 0xff, 0xc0, 0, 17, 8, 0x01, 0x90, 0x02, 0x58, 3, 0, 0, 0, 0];
    final sut = await openEpub(newNovel(extra: {'OEBPS/photo.jpg': photo}));

    expect(await sut.getPictureSize('OEBPS/photo.jpg'), (width: 600, height: 400));
  });

  group('places', () {
    test('are counted as the official app does', () async {
      // It counts steps of 1024 characters, starting anew in each file: 3, 1 and 2 here.
      final sut = await openEpub(newBookOf([2100, 10, 1500]));

      expect(sut.progressAt((chapter: 0, offset: 0)), 0);
      expect(sut.progressAt((chapter: 1, offset: 0)), closeTo(3 / 6, 1e-9));
      expect(sut.progressAt((chapter: 2, offset: 1024)), closeTo(5 / 6, 1e-9));
    });

    test('are found again after going through the server', () async {
      final sut = await openEpub(newBookOf([2100, 0, 10, 45000, 1500]));

      for (final place in [
        (chapter: 0, offset: 0),
        (chapter: 0, offset: 2099),
        (chapter: 2, offset: 0),
        (chapter: 3, offset: 0),
        (chapter: 3, offset: 44444),
        (chapter: 4, offset: 1499),
      ]) {
        final ticks = textTicks(sut.progressAt(place));
        final item = BaseItemDto({
          'UserData': {'PlaybackPositionTicks': ticks},
        });
        final found = sut.placeAt(item.textProgress);

        expect(found.chapter, place.chapter);
        expect(found.offset, closeTo(place.offset, 1));
      }
    });

    test('at either end stay inside the book', () async {
      final sut = await openEpub(newBookOf([100, 100]));

      expect(sut.placeAt(-1), (chapter: 0, offset: 0));
      expect(sut.placeAt(1), (chapter: 1, offset: 100));
      expect(sut.placeAt(2), (chapter: 1, offset: 100));
    });

    test('are all the start in a book without a word', () async {
      final sut = await openEpub(newBookOf([0]));

      expect(sut.progressAt((chapter: 0, offset: 0)), 0);
      expect(sut.placeAt(0.5), (chapter: 0, offset: 0));
    });
  });

  test('opens a long book away from this isolate', () async {
    final sut = await openEpub(newBookOf([for (var i = 0; i < 40; i++) 60000]));

    expect((await sut.getChapter(39)).length, 60000);
    expect(sut.placeAt(0.5).chapter, 20);
  });

  group('Comic', () {
    test('puts its pages in the order people number them', () async {
      final sut = await openComic({
        'page 10.jpg': [10],
        'page 2.jpg': [2],
        'Page 1.JPG': [1],
        '__MACOSX/page 1.jpg': [0],
        'extra/__MACOSX/page 1.jpg': [0],
        '._page 2.jpg': [0],
        '.jpg': [0],
        'notes.txt': [0],
      });

      expect(sut.pageCount, 3);
      expect(await Future.wait([for (var i = 0; i < 3; i++) sut.getPage(i)]), [
        [1],
        [2],
        [10],
      ]);
    });

    test('is read from the right only when it says so', () async {
      String facts(String value) => '<ComicInfo><Manga>$value</Manga></ComicInfo>';

      expect(
        (await openComic({
          '1.png': [1],
          'ComicInfo.xml': facts('YesAndRightToLeft'),
        })).isRightToLeft,
        isTrue,
      );
      expect(
        (await openComic({
          '1.png': [1],
          'ComicInfo.xml': facts('Yes'),
        })).isRightToLeft,
        isFalse,
      );
      expect(
        (await openComic({
          '1.png': [1],
        })).isRightToLeft,
        isFalse,
      );
    });

    test('shows two pages together, unless one is the cover or wide', () async {
      final tall = newPicture(600, 900);
      final sut = await openComic({
        '1.png': tall,
        '2.png': tall,
        '3.png': tall,
        '4.png': newPicture(1200, 900),
        '5.png': tall,
        '6.png': tall,
        '7.png': tall,
      });

      final spreads = <List<int>>[];
      for (var at = 0; at < sut.pageCount; at = spreads.last.last + 1) {
        spreads.add(await sut.getSpread(at));
      }

      expect(spreads, [
        [0],
        [1, 2],
        [3],
        [4, 5],
        [6],
      ]);
      expect(
        [
          for (final at in [6, 4, 3, 1, 0]) await sut.getSpreadBefore(at),
        ],
        [4, 3, 1, 0, 0],
      );
    });

    test('shows a page it cannot measure on its own', () async {
      final tall = newPicture(600, 900);
      final sut = await openComic({'1.png': tall, '2.png': tall, '3.png': Uint8List(40), '4.png': tall});

      expect(await sut.getSpread(1), [1]);
      expect(await sut.getSpread(2), [2]);
    });

    for (final (name, archive, problem) in [
      ('an empty archive', newZip({}), BookProblem.damaged),
      ('one without a picture it can show', newZip({'1.avif': 'x', 'notes.txt': 'x'}), BookProblem.unsupported),
      ('one that is locked', newZip({'1.jpg': 'x', '2.jpg': 'x'}, isLocked: true), BookProblem.protected),
      ('one that is packed oddly', newZip({'1.jpg': 'x'}, method: 14), BookProblem.unsupported),
    ]) {
      test('says what is wrong with $name', () async {
        await expectLater(ZipArchive.open(MemorySource(archive)).then(Comic.open), throwsProblem(problem));
      });
    }
  });
}
