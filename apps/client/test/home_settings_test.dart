import 'package:client/components/row_list.dart';
import 'package:client/components/row_pull.dart';
import 'package:client/components/row_tools.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'home_view_test.dart' show readRows, titles;

const _films = {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'};
const _series = {'Id': 'series', 'Name': 'Series', 'Type': 'CollectionFolder', 'CollectionType': 'tvshows'};
const _sets = {'Id': 'sets', 'Name': 'Sets', 'Type': 'CollectionFolder', 'CollectionType': 'boxsets'};

/// Keeps the settings of a person the way the server does.
Map<String, Object?> _newAnswers({required bool canChange, required List<Map<String, Object?>> libraries}) {
  var configuration = <String, Object?>{'HidePlayedInLatest': true};
  var settings = <String, Object?>{
    'CustomPrefs': {
      'homesection0': 'resume',
      'homesection1': 'latestmedia',
      for (var i = 2; i < 10; i++) 'homesection$i': 'none',
    },
  };
  List<Object?> idsOf(String field) => configuration[field] as List<Object?>? ?? const [];
  return {
    'GET /Users/Me': (ApiRequest _) => {
      'Id': 'u1',
      'Policy': {'EnableUserPreferenceAccess': canChange},
      'Configuration': configuration,
    },
    'POST /Users/Configuration': (ApiRequest request) {
      configuration = request.body! as Map<String, Object?>;
      return null;
    },
    'GET /DisplayPreferences/usersettings': (ApiRequest _) => settings,
    'POST /DisplayPreferences/usersettings': (ApiRequest request) {
      settings = request.body! as Map<String, Object?>;
      return null;
    },
    'GET /UserViews': (ApiRequest request) {
      final order = idsOf('OrderedViews');
      final isAll = request.uri.queryParameters['includeHidden'] == 'true';
      return newPage(
        [
          for (final view in libraries)
            if (isAll || !idsOf('MyMediaExcludes').contains(view['Id'])) view,
        ]..sort((a, b) => order.indexOf(a['Id']).compareTo(order.indexOf(b['Id']))),
      );
    },
    'GET /UserViews/GroupingOptions': [
      {'Id': 'films', 'Name': 'Films'},
      {'Id': 'more', 'Name': 'More films'},
    ],
  };
}

void main() {
  /// Goes to the settings, past [libraries] in the row above, and to the page about home.
  Future<TestContext> open(
    WidgetTester tester, {
    bool canChange = true,
    List<Map<String, Object?>> libraries = const [_films, _series, _sets],
    String? page,
    Size? phone,
  }) async {
    final ctx = TestContext(tester, _newAnswers(canChange: canChange, libraries: libraries));
    await ctx.start(phone: phone);
    if (phone == null) {
      await ctx.press([up, for (var i = 0; i < libraries.length + 2; i++) right, down]);
      await ctx.choose('Home');
    } else {
      await ctx.openSettings('Home');
    }
    if (page != null) {
      await ctx.choose(page);
    }
    return ctx;
  }

  List<String> rows(WidgetTester tester) =>
      tester.widgetList<PictureRow>(find.byType(PictureRow)).map((row) => row.title).toList();

  String? detailOf(WidgetTester tester, String library) =>
      tester.widgetList<PictureRow>(find.byType(PictureRow)).singleWhere((row) => row.title == library).detail;

  testWidgets('a row takes what someone chooses, and gives what it had to the row that lost it', (tester) async {
    final ctx = await open(tester, page: 'Rows');

    await ctx.press([select]);
    await ctx.choose('What is new, one row for each library');
    await ctx.back();
    await ctx.back();
    await ctx.back();
    await ctx.press([for (var i = 0; i < 5; i++) left, down]);

    expect(await readRows(ctx), ['New in Films', 'New in Series', 'Continue watching']);
    await ctx.finish();
  });

  testWidgets('Continue watching takes in Next up, once someone wants that', (tester) async {
    final ctx = await open(tester);

    await ctx.choose('Continue watching and Next up in one row');
    await ctx.back();
    await ctx.back();
    await ctx.press([for (var i = 0; i < 5; i++) left, down]);

    expect(await readRows(ctx), ['Continue watching', 'New in Films', 'New in Series']);
    expect(ctx.server.to('/Shows/NextUp'), hasLength(1));
    expect(ctx.server.to('/DisplayPreferences/usersettings').where((request) => request.method == 'POST'), isEmpty);
    await ctx.finish();
  });

  testWidgets('suggestions come below the other rows, once someone wants them', (tester) async {
    final ctx = await open(tester);
    ctx.server.answers['GET /Movies/Recommendations'] = [
      {
        'RecommendationType': 'SimilarToRecentlyPlayed',
        'BaselineItemName': 'Glass Forest',
        'Items': [newFilm(7), newFilm(8), newFilm(9)],
      },
    ];
    ctx.server.answers['GET /Items'] = newPage([newFilm(7), newFilm(8), newFilm(9)]);

    await ctx.choose('Suggestions below the other rows');
    await ctx.back();
    await ctx.back();
    await ctx.press([for (var i = 0; i < 5; i++) left, for (var i = 0; i < 5; i++) down]);

    expect(titles(tester), contains('Because you watched Glass Forest'));
    await ctx.finish();
  });

  testWidgets('a pinned collection is moved and removed among the rows', (tester) async {
    const christmas = BaseItemDto({'Id': 'set', 'Name': 'Christmas', 'Type': 'BoxSet'});
    final ctx = await open(tester);
    ctx.server.answers['GET /Items/set'] = christmas.json;
    ctx.session.home.rows.pin(christmas);
    await ctx.choose('Rows');

    await ctx.choose('Christmas');
    expect(ctx.choices, [
      'At the top',
      'Under Continue watching',
      'Under What is new, one row for each library',
      'Remove from the home screen',
    ]);
    await ctx.choose('Under Continue watching');
    expect(ctx.isHighlighted('Christmas'), isTrue);
    await ctx.shoot('pinned-settings');
    await ctx.back();
    await ctx.back();
    await ctx.back();
    await ctx.press([for (var i = 0; i < 5; i++) left, down]);
    expect(await readRows(ctx), ['Continue watching', 'Christmas', 'New in Films', 'New in Series']);

    ctx.session.home.rows.remove('set');
    await ctx.settle();
    await ctx.press([up, up]);
    expect(await readRows(ctx), ['Continue watching', 'New in Films', 'New in Series']);
    await ctx.finish();
  });

  testWidgets('live TV is only offered to those who may watch it', (tester) async {
    final ctx = await open(tester, page: 'Rows');

    await ctx.press([select]);

    expect(find.text('Next up'), findsOneWidget);
    expect(find.text('On now'), findsNothing);
    await ctx.finish();
  });

  testWidgets('a library is moved with up and down, and Back puts it where it was', (tester) async {
    final ctx = await open(tester, page: 'Libraries');
    expect(rows(tester), ['Films', 'Series', 'Sets']);

    await ctx.press([select]);
    await ctx.choose('Move');
    await ctx.press([down]);
    expect(rows(tester), ['Series', 'Films', 'Sets']);
    await ctx.back();
    expect(rows(tester), ['Films', 'Series', 'Sets']);

    await ctx.press([select]);
    await ctx.choose('Move');
    await ctx.press([down, down, select]);

    expect(rows(tester), ['Series', 'Sets', 'Films']);
    final saved = ctx.server.to('/Users/Configuration').single.body! as Map<String, Object?>;
    expect(saved['OrderedViews'], ['series', 'sets', 'films']);
    await ctx.finish();
  });

  group('a library under a finger', () {
    const phone = Size(390, 844);
    Offset gripOf(WidgetTester tester, String name) => tester.getCenter(
      find.descendant(
        of: find.ancestor(of: find.text(name), matching: find.byType(RowTools)),
        matching: find.byType(RowGrip),
      ),
    );
    List<Object?> saved(TestContext ctx) => [
      for (final request in ctx.server.to('/Users/Configuration')) (request.body! as Map)['OrderedViews'],
    ];

    testWidgets('is pulled to its place by its grip', (tester) async {
      final ctx = await open(tester, page: 'Libraries', phone: phone);
      expectTargets(tester);

      await ctx.fingers.pull(
        gripOf(tester, 'Films'),
        gripOf(tester, 'Sets'),
        meanwhile: () async => expect(find.textContaining('to move it'), findsNothing),
      );
      await ctx.settle();

      expect(rows(tester), ['Series', 'Sets', 'Films']);
      expect(saved(ctx), [
        ['series', 'sets', 'films'],
      ]);
      await ctx.finish();
    });

    testWidgets('goes back when the system takes the finger away', (tester) async {
      final ctx = await open(tester, page: 'Libraries', phone: phone);
      final finger = await ctx.fingers.touch(gripOf(tester, 'Films'));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(0, 12));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(rows(tester).first, 'Series');

      await finger.cancel();
      await ctx.settle();

      expect(rows(tester), ['Films', 'Series', 'Sets']);
      expect(saved(ctx), isEmpty);
      await ctx.finish();
    });

    testWidgets('has no grip where nothing may be changed', (tester) async {
      final ctx = await open(tester, page: 'Libraries', phone: phone, canChange: false);

      expect(rows(tester), ['Films', 'Series', 'Sets']);
      expect(find.byType(RowGrip), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('a hidden library leaves the row above, and can be shown again from here', (tester) async {
    final ctx = await open(tester, page: 'Libraries');

    await ctx.press([down, down, select]);
    expect(find.text('Leave it out of the rows on the home screen'), findsNothing);
    await ctx.choose('Hide this library');
    await ctx.back();
    expect(detailOf(tester, 'Sets'), 'Hidden');
    await ctx.back();
    await ctx.back();
    expect(find.text('Sets'), findsNothing);

    await ctx.press([select]);
    await ctx.press([down, select]);
    expect(rows(tester), ['Films', 'Series', 'Sets']);
    await ctx.finish();
  });

  testWidgets('a library opens on the tab chosen for it', (tester) async {
    final ctx = await open(tester, page: 'Libraries');

    await ctx.press([select]);
    await ctx.choose('Opens on');
    await ctx.choose('Genres');
    await ctx.back();

    expect(detailOf(tester, 'Films'), 'Opens on Genres');
    final saved = ctx.server.requests.lastWhere((request) => request.method == 'POST').body! as Map<String, Object?>;
    expect((saved['CustomPrefs']! as Map)['landing-films'], 'genres');
    await ctx.finish();
  });

  for (final (kind, tab, setting) in [
    ('livetv', 'Channels', ('landing-livetv', 'channels')),
    ('homevideos', 'Albums', ('landing-other', 'photoalbums')),
    ('music', 'Albums', ('landing-other', 'albums')),
  ]) {
    testWidgets('so does a library of $kind', (tester) async {
      final ctx = await open(
        tester,
        page: 'Libraries',
        libraries: [
          {'Id': 'other', 'Name': 'Other', 'Type': 'CollectionFolder', 'CollectionType': kind},
        ],
      );

      await ctx.press([select]);
      await ctx.choose('Opens on');
      await ctx.choose(tab);
      await ctx.back();

      expect(detailOf(tester, 'Other'), 'Opens on $tab');
      final saved = ctx.server.requests.lastWhere((request) => request.method == 'POST').body! as Map<String, Object?>;
      expect((saved['CustomPrefs']! as Map)[setting.$1], setting.$2);
      await ctx.finish();
    });
  }

  testWidgets('libraries can become one', (tester) async {
    final ctx = await open(tester, page: 'Combine libraries');

    await ctx.choose('More films');

    final saved = ctx.server.to('/Users/Configuration').single.body! as Map<String, Object?>;
    expect(saved['GroupedFolders'], ['more']);
    await ctx.finish();
  });

  testWidgets('without permission only what belongs to this app and the start of each library is left', (tester) async {
    final ctx = await open(tester, canChange: false);
    expect(find.text('Combine libraries'), findsNothing);
    expect(find.text("Leave out what I've watched from what is new"), findsNothing);

    await ctx.choose('Libraries');
    await ctx.press([select]);

    expect(find.text('Opens on'), findsOneWidget);
    expect(find.text('Move'), findsNothing);
    expect(find.text('Hide this library'), findsNothing);
    await ctx.finish();
  });
}
