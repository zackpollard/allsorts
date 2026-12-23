import 'package:client/screens/books/page_layout.dart';
import 'package:client/screens/books/page_look.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/core/test/archives.dart';
import 'harness.dart';

const screen = Size(1280, 720);

void main() {
  PageLook newLook({TextSize size = TextSize.medium, bool hasTwoColumns = true}) => PageLook(
    BookPreferences(MemoryStore(), 'me')
      ..textSize.value = size
      ..hasTwoColumns.value = hasTwoColumns,
    screen: screen,
    around: const TextStyle(fontFamily: 'Figtree'),
  );

  Future<List<BookPage>> make(
    WidgetTester tester,
    String body, {
    PageLook? look,
    bool isRightToLeft = false,
    Map<String, Object> pictures = const {},
  }) async => (await tester.runAsync(() async {
    await TestContext.loadRealText();
    final book = await openEpub(
      newNovel(
        extra: {
          'OEBPS/text/one.xhtml': '<html><body>$body</body></html>',
          for (final MapEntry(:key, :value) in pictures.entries) 'OEBPS/text/$key': value,
        },
      ),
    );
    final chapter = await book.getChapter(0);
    return PageLayout(book: book, look: look ?? newLook(), isRightToLeft: isRightToLeft).make(chapter.blocks);
  }))!;

  String sentence(int number) =>
      'Sentence $number is long enough to run over more than one line of a narrow column, twice.';

  for (final size in TextSize.values) {
    for (final hasTwoColumns in [true, false]) {
      for (final isRightToLeft in [true, false]) {
        testWidgets('${size.name} text in ${hasTwoColumns ? 'two columns' : 'one column'}'
            '${isRightToLeft ? ' from right to left' : ''} is all there, and stays on the page', (tester) async {
          final body = [
            for (var i = 0; i < 60; i++) ...[
              if (i % 15 == 0) '<h2>Heading $i</h2>',
              i % 7 == 0 ? '<ul><li>${sentence(i)}</li></ul>' : '<p>${sentence(i)}</p>',
              if (i % 20 == 10) '<hr/>',
            ],
          ].join();

          final look = newLook(size: size, hasTwoColumns: hasTwoColumns);
          final pages = await make(tester, body, look: look, isRightToLeft: isRightToLeft);

          final words = pages.map((page) => page.text).join(' ').replaceAll(RegExp(r'\s+'), ' ');
          for (var i = 0; i < 60; i++) {
            expect(sentence(i).allMatches(words), hasLength(1));
          }
          for (final (index, page) in pages.indexed) {
            expect(page.start, index == 0 ? 0 : pages[index - 1].end);
            for (final piece in page.pieces) {
              expect(look.pageArea.inflate(0.1).contains(piece.place.topLeft), isTrue);
              expect(look.pageArea.inflate(0.1).contains(piece.place.bottomRight), isTrue);
            }
          }
        });
      }
    }
  }

  testWidgets('keeps a heading together with the text after it', (tester) async {
    final look = newLook(hasTwoColumns: false);
    final lines = (look.pageArea.height / look.lineHeight).floor();
    for (var before = 1; before < lines; before++) {
      final body = '<p>${List.filled(before, 'Line').join('<br/>')}</p><h2>Heading</h2><p>After it.</p>';

      final pages = await make(tester, body, look: look);

      expect(pages.singleWhere((page) => page.text.contains('Heading')).text, contains('After it.'));
    }
  });

  testWidgets('gives a picture that stands alone the whole page', (tester) async {
    final pages = await make(tester, '<img src="map.png"/>', pictures: {'map.png': newPicture(3000, 2000)});

    final picture = pages.single.pieces.single;
    expect(picture, isA<PicturePiece>());
    expect(picture.place.center.dx, screen.width / 2);
    expect(picture.place.height, newLook().pageArea.height);
  });

  testWidgets('puts a picture among the text, no larger than the column', (tester) async {
    final pages = await make(
      tester,
      '<p>Before.</p><img src="map.png"/><p>After.</p>',
      pictures: {'map.png': newPicture(3000, 1000)},
    );

    final picture = pages.expand((page) => page.pieces).whereType<PicturePiece>().single;
    expect(picture.place.width, moreOrLessEquals(newLook().columnSize.width));
    expect(pages.map((page) => page.text).join('\n'), 'Before.\nAfter.');
  });

  testWidgets('says what a picture that is missing would have shown', (tester) async {
    final pages = await make(tester, '<p>Before.</p><img src="gone.png" alt="A map"/><img src="gone.png"/>');

    expect(pages.single.text, 'Before.\nA map');
  });

  testWidgets('makes no page of nothing', (tester) async {
    expect(await make(tester, ' '), isEmpty);
  });
}
