import 'package:client/components/item_card.dart';
import 'package:client/icons.dart';
import 'package:client/screens/books/book_screen.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/home_shell.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../../packages/core/test/archives.dart';
import 'books_test.dart' show firstLine, newBook, newStory;
import 'harness.dart';
import 'home_view_test.dart' show highlighted, titles;

Map<String, Object?> newAudioFile(int number, {Map<String, Object?> extra = const {}}) => {
  'Id': 'a$number',
  'Name': 'Winter $number',
  'Type': 'AudioBook',
  'MediaType': 'Audio',
  'Album': 'Nine Winters',
  'ParentId': 'winters',
  'RunTimeTicks': const Duration(minutes: 15).inTicks,
  'MediaSources': [
    {
      'Id': 'source$number',
      'Container': 'mkv',
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {'Type': 'Audio', 'Index': 0, 'Codec': 'aac'},
      ],
    },
  ],
  ...extra,
};

void main() {
  /// Opens the page of a book from wherever the app is.
  Future<TestContext> openPage(
    WidgetTester tester,
    Map<String, Object?> item, [
    Map<String, Object?> extra = const {},
  ]) async {
    final ctx = TestContext(tester, {'GET /Items/${item['Id']}': item, ...extra});
    ctx.server.files['/Items/${item['Id']}/File'] = newZip(newStory());
    await ctx.start();
    openItem(tester.element(find.byType(HomeShell)), BaseItemDto(item));
    await ctx.settle();
    return ctx;
  }

  group('page', () {
    testWidgets('of a book opens it at its start', (tester) async {
      final ctx = await openPage(tester, newBook('b1'));
      expect(find.text('Read from the beginning'), findsNothing);
      expect(find.text('Finished'), findsOneWidget);
      expect(find.textContaining('Ends at'), findsNothing);

      await ctx.press([select]);

      expect(firstLine(tester), '1.1');
      await ctx.finish();
    });

    testWidgets('of a book that was begun opens it there, or at its start', (tester) async {
      final ctx = await openPage(tester, newBook('b1', ticks: textTicks(0.5)));

      await ctx.press([select]);
      expect(firstLine(tester), startsWith('2.'));
      await ctx.back();
      await ctx.press([right, select]);

      expect(firstLine(tester), '1.1');
      await ctx.finish();
    });

    testWidgets('has no way to read for someone who may not', (tester) async {
      final ctx = await openPage(tester, newBook('b1'), {
        'GET /Users/Me': {
          'Policy': {'EnableMediaPlayback': false},
        },
      });

      expect(find.text('Read'), findsNothing);
      expect(find.text('Finished'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leads to other books of its genre', (tester) async {
      final book = newBook(
        'b1',
        extra: {
          'GenreItems': [
            {'Id': 'g1', 'Name': 'Travel'},
          ],
        },
      );
      final ctx = await openPage(tester, book, {
        'GET /Items': newPage([book]),
      });

      await ctx.press([down, select]);

      final query = ctx.server.to('/Items').last.uri.queryParametersAll;
      expect((query['genreIds']?.single, query['includeItemTypes']?.join(',')), ('g1', 'Book,AudioBook'));
      await ctx.finish();
    });

    testWidgets('of a comic starts its row of others at itself, and opens them in its place', (tester) async {
      final comics = [
        for (var i = 1; i <= 3; i++) newBook('b$i', extension: 'cbz', extra: {'SeriesName': 'Moon Patrol'}),
      ];
      final ctx = await openPage(tester, comics[1], {
        'GET /Items': newPage(comics),
        for (final comic in comics) 'GET /Items/${comic['Id']}': comic,
      });
      expect(titles(tester), ['Moon Patrol']);

      await ctx.press([down]);
      expect(highlighted(tester), 'Book b2');
      await ctx.press([right, select]);

      expect(find.text('Book b3'), findsWidgets);
      await ctx.back();
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.text('Moon Patrol'), findsNothing);
      await ctx.finish();
    });
  });

  group('audiobook', () {
    final files = [for (var i = 1; i <= 3; i++) newAudioFile(i)];
    final answers = {
      'GET /Items': newPage(files),
      for (final file in files) ...{
        'GET /Items/${file['Id']}': file,
        'POST /Items/${file['Id']}/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': file['MediaSources']},
      },
    };

    testWidgets('plays on with its later files', (tester) async {
      final ctx = await openPage(tester, files[1], answers);
      expect(titles(tester), ['Nine Winters']);

      await ctx.press([select]);

      expect(ctx.session.player.queue.state.value.entries.map((entry) => entry.item.id), ['a2', 'a3']);
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('lists chapters without pictures, and plays from the chosen one', (tester) async {
      final ctx = await openPage(
        tester,
        newAudioFile(
          1,
          extra: {
            'Album': 'Winter 1',
            'Chapters': [
              for (var i = 0; i < 4; i++)
                {'Name': 'Part ${i + 1}', 'StartPositionTicks': Duration(minutes: i * 3).inTicks},
            ],
          },
        ),
        {'POST /Items/a1/PlaybackInfo': answers['POST /Items/a1/PlaybackInfo']},
      );
      expect(titles(tester), ['Chapters']);

      await ctx.press([down, right, right, select]);

      expect(ctx.platform.player.sessions.single.log, ['seek 360', 'play']);
      await ctx.finish();
    });
  });

  group('library', () {
    Future<TestContext> openLibrary(WidgetTester tester) async {
      final item = newBook('b1', ticks: textTicks(0.5));
      final ctx = TestContext(tester, {
        'GET /UserViews': newPage([
          {'Id': 'books', 'Name': 'Books', 'Type': 'CollectionFolder', 'CollectionType': 'books'},
        ]),
        'GET /Items': newPage([item, newAudioFile(1)]),
        'GET /Items/b1': item,
        'GET /Persons': newPage([
          {'Id': 'p', 'Name': 'Ada Berg', 'Type': 'Person'},
        ]),
      });
      ctx.server.files['/Items/b1/File'] = newZip(newStory());
      await ctx.start();
      await ctx.press([up, right, select]);
      return ctx;
    }

    testWidgets('says what each card is a part of', (tester) async {
      final ctx = await openLibrary(tester);

      final cards = tester.widgetList<ItemCard>(find.byType(ItemCard));
      expect(cards.map((card) => captionAnywhere(card.item).detail), [null, 'Nine Winters']);
      await ctx.finish();
    });

    testWidgets('has nothing to play in a folder of books', (tester) async {
      final ctx = await openLibrary(tester);

      expect(find.byIcon(AppIcons.shuffle), findsNothing);
      await ctx.finish();
    });

    testWidgets('has the authors in a tab', (tester) async {
      final ctx = await openLibrary(tester);

      await ctx.press([up, up, right, right, down]);

      expect(highlighted(tester), 'Ada Berg');
      expect(ctx.server.to('/Persons').single.uri.queryParameters['personTypes'], 'Author');
      await ctx.finish();
    });

    testWidgets('opens a book with the play key', (tester) async {
      final ctx = await openLibrary(tester);

      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

      expect(firstLine(tester), startsWith('2.'));
      await ctx.back();
      expect(find.byType(BookScreen), findsNothing);
      expect(highlighted(tester), 'Book b1');
      await ctx.finish();
    });

    testWidgets('has a menu that speaks of reading', (tester) async {
      final ctx = await openLibrary(tester);

      await ctx.hold(select);

      for (final label in ['Continue reading', 'Read from the beginning', 'Mark as finished']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Play'), findsNothing);
      await ctx.press([down, select]);
      expect(firstLine(tester), '1.1');
      await ctx.finish();
    });
  });
}
