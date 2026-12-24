import 'dart:async';

import 'package:client/components/artwork_image.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/item_heading.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/components/tabbed_view.dart';
import 'package:client/constants.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

String? highlighted(WidgetTester tester) => tester
    .widgetList<ItemCard>(find.byType(ItemCard))
    .where((card) => card.isFocused)
    .map((card) => card.item.name)
    .firstOrNull;

List<String> titles(WidgetTester tester) =>
    tester.widgetList<ShelfTitle>(find.byType(ShelfTitle)).map((title) => title.title).toList();

/// The titles of the rows from here down, read on the way there, because only those near the screen are built.
Future<List<String>> readRows(TestContext ctx) async {
  final rows = {...titles(ctx.tester)};
  for (var known = 0; known < rows.length;) {
    known = rows.length;
    await ctx.press([down]);
    rows.addAll(titles(ctx.tester));
  }
  return [...rows];
}

Map<String, Object?> newSections(List<String> sections) => {
  'CustomPrefs': {
    for (var i = 0; i < 10; i++) 'homesection$i': 'none',
    for (final (index, section) in sections.indexed) 'homesection$index': section,
  },
};

const _settings = 'GET /DisplayPreferences/usersettings';

void main() {
  testWidgets('shows the rows someone chose, libraries included', (tester) async {
    final ctx = TestContext(tester, {
      _settings: newSections(const ['smalllibrarytiles', 'librarybuttons', 'resume']),
    });
    await ctx.start();

    expect(titles(tester), ['Libraries', 'Libraries', 'Continue watching']);
    expect(highlighted(tester), 'Films');

    await ctx.press([down, select]);
    expect(find.text('100 items'), findsOneWidget);
    await ctx.back();
    await ctx.press([down]);
    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  for (final (kind, start) in [
    ('movies', 'suggestions'),
    ('livetv', 'schedule'),
    ('homevideos', 'photoalbums'),
    ('playlists', 'favorites'),
    ('music', 'songs'),
  ]) {
    testWidgets('a library of $kind opens from its picture as it does from the row above', (tester) async {
      final ctx = TestContext(tester, {
        'GET /UserViews': newPage([
          {'Id': 'one', 'Name': 'The library', 'Type': 'CollectionFolder', 'CollectionType': kind},
        ]),
        _settings: {
          'CustomPrefs': {
            ...newSections(const ['smalllibrarytiles'])['CustomPrefs']! as Map<String, Object?>,
            kind == 'livetv' ? 'landing-livetv' : 'landing-one': start,
          },
        },
      });
      await ctx.start();

      await ctx.press([select]);

      final view = tester.widget<TabbedView>(find.byType(TabbedView));
      expect((view.initialId, view.tabs.length > 1), (start, true));
      expect(find.text('The library'), findsOneWidget);
      expect(view.focusNode!.hasFocus, isTrue);
      await ctx.back();
      expect(highlighted(tester), 'The library');
      await ctx.finish();
    });
  }

  group('what is highlighted', () {
    for (final window in const [Size(1280, 800), Size(820, 1180), Size(390, 844), Size(320, 640)]) {
      testWidgets('is described above the rows in $window', (tester) async {
        final ctx = TestContext(tester, const {});
        await ctx.start(window: window);

        final heading = tester.getRect(find.byType(ItemHeading));
        expect(heading.right, lessThanOrEqualTo(window.width));
        expect(heading.bottom, lessThan(tester.getRect(find.byType(ShelfTitle).first).top));
        await ctx.finish();
      });
    }

    for (final window in const [Size(844, 390), Size(853, 480), Size(568, 320)]) {
      testWidgets('leaves the room to the rows in $window', (tester) async {
        final ctx = TestContext(tester, const {});
        await ctx.start(window: window);

        expect(find.byType(ItemHeading), findsNothing);
        final row = tester.getRect(find.byType(ShelfRow).first);
        final title = tester.getRect(find.descendant(of: find.byType(ShelfTitle).first, matching: find.byType(Text)));
        final bar = find.byType(PlacesBar).evaluate().isEmpty ? null : tester.getRect(find.byType(PlacesBar));
        expect(title.left, greaterThan(bar?.right ?? 0));
        expect(title.top, greaterThan(bar == null ? tester.getRect(find.byType(ButtonRow).first).bottom : 0));
        expect(row.bottom, lessThanOrEqualTo(window.height));
        await ctx.finish();
      });
    }
  });

  testWidgets('says so when there is nothing, and still lets the remote out', (tester) async {
    final ctx = TestContext(tester, {_settings: newSections(const [])});
    await ctx.start();
    expect(find.text('Nothing here yet'), findsOneWidget);

    await ctx.press([up, right, select]);

    expect(find.text('100 items'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('plays the highlighted film with the play key', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    await ctx.press([down, right, LogicalKeyboardKey.mediaPlayPause]);

    expect(ctx.platform.player.sessions, hasLength(1));
    expect(ctx.server.to('/Items/m2/PlaybackInfo'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('can try again when nothing could be loaded', (tester) async {
    final ctx = TestContext(tester, {
      _settings: newSections(const ['resume']),
      'GET /UserItems/Resume': const ServerUnreachable(''),
    });
    await ctx.start();
    expect(find.text("Can't reach your server"), findsOneWidget);
    expect(ctx.isHighlighted('Try again'), isTrue);
    await ctx.press([up]);
    expect(ctx.isHighlighted('Try again'), isFalse);
    await ctx.press([down]);
    expect(ctx.isHighlighted('Try again'), isTrue);

    ctx.server.answers['GET /UserItems/Resume'] = newPage([newFilm(1)]);
    await ctx.press([select]);

    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('moves to the next row when the last film of one was watched', (tester) async {
    final ctx = TestContext(tester, {
      _settings: newSections(const ['resume', 'latestmedia']),
    });
    await ctx.start();
    expect(highlighted(tester), 'Film 1');

    ctx.server.answers['GET /UserItems/Resume'] = newPage(const []);
    ctx.socket.emit(SessionMessageType.userDataChanged, {
      'UserDataList': [
        {'ItemId': 'm1'},
      ],
    });
    await ctx.settle(const Duration(seconds: 4));

    expect(titles(tester), ['New in Films']);
    expect(tester.widget<ShelfTitle>(find.byType(ShelfTitle)).isActive, isTrue);
    await ctx.finish();
  });

  testWidgets('stays on the same film when another row comes above it', (tester) async {
    final ctx = TestContext(tester, {
      _settings: newSections(const ['resume', 'latestmedia']),
      'GET /UserItems/Resume': newPage(const []),
    });
    await ctx.start();
    await ctx.press([right, right]);
    expect(highlighted(tester), 'Film 3');

    ctx.server.answers['GET /UserItems/Resume'] = newPage([newFilm(20)]);
    ctx.socket.emit(SessionMessageType.userDataChanged, {'UserDataList': <Object>[]});
    ctx.socket.emit(SessionMessageType.libraryChanged, {'CollectionFolders': <Object>[]});
    await ctx.settle(const Duration(seconds: 4));

    expect(highlighted(tester), 'Film 3');
    await ctx.press([up]);
    expect(highlighted(tester), 'Film 20');
    expect(titles(tester), ['Continue watching', 'New in Films']);
    await ctx.finish();
  });

  testWidgets('shows a new library at once, and leaves someone where they are', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([up, right, select]);
    await ctx.press([right]);
    expect(highlighted(tester), 'Film 1');

    ctx.server.answers['GET /UserViews'] = newPage([
      {'Id': 'first', 'Name': 'Another', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
      {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
    ]);
    ctx.socket.emit(SessionMessageType.libraryChanged, {
      'CollectionFolders': ['first'],
    });
    await ctx.settle(const Duration(seconds: 4));

    expect(find.text('Another'), findsOneWidget);
    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('goes home when the open library is gone', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([up, right, select]);

    ctx.server.answers['GET /UserViews'] = newPage(const []);
    ctx.socket.emit(SessionMessageType.libraryChanged, {'CollectionFolders': <Object>[]});
    await ctx.settle(const Duration(seconds: 4));

    expect(find.text('Continue watching'), findsOneWidget);
    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('shows what is on now, how far it is, and what follows', (tester) async {
    final now = tester.binding.clock.now().toUtc();
    Map<String, Object?> newProgramme(String name, {required int start, required int end}) => {
      'Id': name,
      'Name': name,
      'Type': 'Program',
      'ChannelName': 'Harbour TV',
      'StartDate': now.add(Duration(minutes: start)).toIso8601String(),
      'EndDate': now.add(Duration(minutes: end)).toIso8601String(),
      // The server gives programmes that it read at the same moment the same one.
      'ImageTags': {'Primary': 'p1'},
    };
    String? backdrop() => tester
        .widgetList<ArtworkImage>(find.byType(ArtworkImage))
        .where((image) => image.width > 900)
        .single
        .artwork
        ?.itemId;
    final ctx = TestContext(tester, {
      _settings: newSections(const ['livetv']),
      'GET /Users/Me': {
        'Id': 'u1',
        'Policy': {'EnableLiveTvAccess': true},
      },
      'GET /LiveTv/Programs/Recommended': newPage([newProgramme('News', start: -15, end: 2)]),
    });
    await ctx.start();
    expect(backdrop(), 'News');
    expect(titles(tester), ['On now']);
    expect(find.textContaining('Harbour TV'), findsWidgets);

    ctx.server.answers['GET /LiveTv/Programs/Recommended'] = newPage([newProgramme('Weather', start: 2, end: 30)]);
    await ctx.settle(const Duration(minutes: 3));

    expect(highlighted(tester), 'Weather');
    expect(backdrop(), 'Weather');
    await ctx.finish();
  });

  testWidgets('shows how far a programme is by the clock of the server', (tester) async {
    final ahead = tester.binding.clock.now().add(const Duration(hours: 1));
    String at(int minutes) => ahead.add(Duration(minutes: minutes)).toUtc().toIso8601String();
    final ctx = TestContext(tester, {
      _settings: newSections(const ['livetv']),
      'GET /Users/Me': {
        'Id': 'u1',
        'Policy': {'EnableLiveTvAccess': true},
      },
      'GET /LiveTv/Programs/Recommended': newPage([
        {'Id': 'p', 'Name': 'News', 'Type': 'Program', 'StartDate': at(-15), 'EndDate': at(15)},
      ]),
    });
    ctx.services.clock.learn(ahead);
    await ctx.start();
    await ctx.settle();

    expect(tester.widget<ProgressLine>(find.byType(ProgressLine)).progress, closeTo(0.5, 0.01));
    await ctx.finish();
  });

  testWidgets('loads again once the line to the server is back', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    ctx.server.answers['GET /UserItems/Resume'] = newPage([newFilm(20)]);

    await ctx.socket.close();
    await ctx.settle(const Duration(seconds: 20));

    expect(highlighted(tester), 'Film 20');
    await ctx.finish();
  });

  testWidgets('asks at once when the line is back, and again for what changes then', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.settle(refreshDelay);
    int asked() => ctx.server.to('/UserItems/Resume').length;
    expect(asked(), 1);

    ctx.socket.hangUp();
    while (ctx.session.events.gaps.value == 0) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    expect(asked(), 2);

    ctx.socket.emit(SessionMessageType.userDataChanged);
    await ctx.settle(refreshDelay * 2);
    expect(asked(), 3);
    await ctx.finish();
  });

  testWidgets('tries again by itself while the server cannot be reached', (tester) async {
    final ctx = TestContext(tester, {
      _settings: newSections(const ['resume']),
      'GET /UserItems/Resume': const ServerUnreachable(''),
    });
    await ctx.start();
    await ctx.settle(const Duration(seconds: 12));

    ctx.server.answers['GET /UserItems/Resume'] = newPage([newFilm(1)]);
    await ctx.settle(const Duration(seconds: 6));

    expect(highlighted(tester), 'Film 1');
    final asked = ctx.server.to('/UserItems/Resume').length;
    await ctx.settle(const Duration(seconds: 20));
    expect(ctx.server.to('/UserItems/Resume'), hasLength(asked));
    await ctx.finish();
  });

  testWidgets('tries again for a row that is missing among others', (tester) async {
    final ctx = TestContext(tester, {
      _settings: newSections(const ['resume', 'latestmedia']),
      'GET /UserItems/Resume': const ServerUnreachable(''),
    });
    await ctx.start();
    expect(titles(tester), ['New in Films']);

    ctx.server.answers['GET /UserItems/Resume'] = newPage([newFilm(1)]);
    await ctx.settle(const Duration(seconds: 6));
    await ctx.press([up]);

    expect(titles(tester), ['Continue watching', 'New in Films']);
    await ctx.finish();
  });

  testWidgets('waits for the end of a video before it shows what changed meanwhile', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([select]);
    await ctx.press([select]);
    expect(ctx.platform.player.sessions, hasLength(1));
    final asked = ctx.server.to('/Items/Latest').length;

    ctx.socket.emit(SessionMessageType.libraryChanged, {
      'CollectionFolders': ['films'],
    });
    await ctx.settle(const Duration(seconds: 4));
    expect(ctx.server.to('/Items/Latest'), hasLength(asked));

    await ctx.back();
    expect(ctx.server.to('/Items/Latest').length, greaterThan(asked));
    await ctx.finish();
  });

  testWidgets('loads nothing between two videos, and once when the last is over', (tester) async {
    final ctx = TestContext(tester, {'GET /Items/m1': newFilm(1), 'GET /Items/m2': newFilm(2)});
    await ctx.start();
    int asked() => ctx.server.to('/UserItems/Resume').length;
    final before = asked();

    unawaited(ctx.session.player.playAll([BaseItemDto(newFilm(1)), BaseItemDto(newFilm(2))]));
    await ctx.settle();
    unawaited(ctx.session.player.next());
    await ctx.settle(const Duration(seconds: 10));
    expect(ctx.platform.player.sessions, hasLength(2));
    expect(asked(), before);

    await ctx.back();
    expect(asked(), before + 1);
    await ctx.settle(const Duration(seconds: 4));
    expect(asked(), before + 1);
    await ctx.finish();
  });

  group('after a video', () {
    Map<String, Object?> threeLibraries() => {
      _settings: newSections(const ['resume', 'latestmedia']),
      'GET /UserViews': newPage([
        for (final id in const ['films', 'documentaries', 'concerts'])
          {'Id': id, 'Name': id, 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
      ]),
      'GET /Items/Latest': (ApiRequest request) => switch (request.uri.queryParameters['parentId']) {
        'films' => [newFilm(1), newFilm(2)],
        'documentaries' => [newFilm(3)],
        _ => [newFilm(4)],
      },
    };

    List<String?> latest(TestContext ctx) => [
      for (final ApiRequest(:uri) in ctx.server.to('/Items/Latest')) uri.queryParameters['parentId'],
    ];

    testWidgets('only the rows that show it load again', (tester) async {
      final ctx = TestContext(tester, threeLibraries());
      await ctx.start();
      expect(latest(ctx), unorderedEquals(['films', 'documentaries', 'concerts']));
      unawaited(ctx.session.player.playAll([BaseItemDto(newFilm(1))]));
      await ctx.settle(const Duration(seconds: 10));
      ctx.server.requests.clear();

      await ctx.back();
      await ctx.settle(const Duration(seconds: 4));

      expect(ctx.server.to('/UserItems/Resume'), hasLength(1));
      expect(latest(ctx), ['films']);
      await ctx.finish();
    });

    testWidgets('everything loads again when the line was down meanwhile', (tester) async {
      final ctx = TestContext(tester, threeLibraries());
      await ctx.start();
      unawaited(ctx.session.player.playAll([BaseItemDto(newFilm(1))]));
      await ctx.settle();
      ctx.server.requests.clear();

      await ctx.socket.close();
      await ctx.settle(const Duration(seconds: 20));
      expect(latest(ctx), isEmpty);
      await ctx.back();

      await ctx.settle(refreshDelay * 2);
      expect(latest(ctx), unorderedEquals(['films', 'documentaries', 'concerts']));
      expect(ctx.server.to('/UserItems/Resume'), hasLength(1));
      await ctx.finish();
    });
  });
}
