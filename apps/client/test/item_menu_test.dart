import 'dart:async';

import 'package:client/screens/details_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

Map<String, Object?> _newMe(Map<String, Object?> policy) => {
  'Id': 'u1',
  'Policy': {'EnableMediaPlayback': true, ...policy},
};

final _admin = _newMe(const {'IsAdministrator': true, 'EnableCollectionManagement': true});

final _halfSeen = {
  'UserData': {'PlaybackPositionTicks': const Duration(minutes: 5).inTicks},
};

const _list = <String, Object?>{'Id': 'list', 'Name': 'Sunday', 'Type': 'Playlist'};

/// Holds select on this item in the row of new things.
Future<TestContext> _openMenu(
  WidgetTester tester,
  Map<String, Object?> item, [
  Map<String, Object?> answers = const {},
]) async {
  final ctx = TestContext(tester, {
    'GET /Items/Latest': [item],
    'GET /Items/${item['Id']}': item,
    ...answers,
  });
  await ctx.start();
  await ctx.press([down]);
  await ctx.hold(select);
  return ctx;
}

void main() {
  group('offers', () {
    final cases = [
      (
        'a film for someone who may only watch',
        newFilm(1),
        _newMe(const {}),
        [
          'Play',
          'Details',
          'Mark as watched',
          'Add to favourites',
          'Play on another device',
          'Add to a playlist',
          'About the file',
        ],
      ),
      (
        'a film for whoever looks after the server',
        newFilm(1, extra: {..._halfSeen, 'CanDelete': true}),
        _admin,
        [
          'Resume',
          'Play from the start',
          'Details',
          'Mark as watched',
          'Add to favourites',
          'Play on another device',
          'Remove from Continue watching',
          'Add to a playlist',
          'Add to a collection',
          'About the file',
          'Search for subtitles',
          'Refresh information',
          'Delete',
        ],
      ),
      (
        'a film for someone who may not play',
        newFilm(1),
        _newMe(const {'EnableMediaPlayback': false}),
        ['Details', 'Mark as watched', 'Add to favourites', 'Add to a playlist', 'About the file'],
      ),
      (
        'a series',
        const <String, Object?>{'Id': 'series', 'Name': 'Harbour', 'Type': 'Series'},
        _newMe(const {}),
        [
          'Play',
          'Shuffle',
          'Details',
          'Mark as watched',
          'Add to favourites',
          'Play on another device',
          'Add to a playlist',
        ],
      ),
      (
        'an episode',
        {
          ...newFilm(1),
          'Type': 'Episode',
          'SeriesId': 'series',
          'SeriesName': 'Harbour',
          'SeasonId': 'season',
          'MediaSources': null,
        },
        _newMe(const {}),
        [
          'Play',
          'Details',
          'Mark as watched',
          'Add to favourites',
          'Play on another device',
          'Add to a playlist',
          'Go to the series',
          'Go to the season',
        ],
      ),
    ];
    for (final (name, item, me, labels) in cases) {
      testWidgets(name, (tester) async {
        final ctx = await _openMenu(tester, item, {'GET /Users/Me': me});

        expect(ctx.choices, labels);
        await ctx.finish();
      });
    }

    testWidgets('what is known when the server does not answer', (tester) async {
      final ctx = await _openMenu(tester, newFilm(1), {'GET /Items/m1': const ServerUnreachable('')});

      expect(ctx.choices, contains('Mark as watched'));
      await ctx.finish();
    });

    testWidgets('what takes a request as soon as it is known, and stays on the same choice', (tester) async {
      final full = Completer<Object?>();
      final ctx = await _openMenu(tester, {...newFilm(1), 'MediaSources': null}, {'GET /Items/m1': full});
      expect(ctx.choices, isNot(contains('Delete')));

      await ctx.press([down, down]);
      full.complete(newFilm(1, extra: {..._halfSeen, 'CanDelete': true}));
      await ctx.settle();
      expect(ctx.choices, contains('Delete'));
      ctx.server.answers['POST /UserPlayedItems/m1'] = <String, Object?>{};
      await ctx.press([select]);

      expect(ctx.server.changes, ['POST /UserPlayedItems/m1']);
      await ctx.finish();
    });
  });

  group('deleting', () {
    final film = newFilm(1, extra: const {'CanDelete': true});

    testWidgets('asks first, and starts on keeping it', (tester) async {
      final ctx = await _openMenu(tester, film);

      await ctx.choose('Delete');
      expect(find.text('Delete Film 1?'), findsOneWidget);
      await ctx.press([select]);

      expect(ctx.server.changes, isEmpty);
      await ctx.finish();
    });

    testWidgets('leaves the page of what is gone', (tester) async {
      final ctx = await TestContext.onPageOf(tester, film, {'DELETE /Items/m1': 204});
      await ctx.press([right, right, right, select]);

      await ctx.choose('Delete');
      ctx.server.answers['GET /Items/Latest'] = [newFilm(2)];
      await ctx.press([right, select]);

      expect(ctx.server.changes, ['DELETE /Items/m1']);
      expect(find.byType(DetailsScreen), findsNothing);
      expect(find.text('Film 1 was deleted'), findsOneWidget);
      await ctx.settle(const Duration(seconds: 5));
      expect(find.text('Film 1 was deleted'), findsNothing);
      await ctx.press([select]);
      expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen)).itemId, 'm2');
      await ctx.finish();
    });

    testWidgets('says so when the server refuses, and stays', (tester) async {
      final ctx = await TestContext.onPageOf(tester, film, {'DELETE /Items/m1': 403});
      await ctx.press([right, right, right, select]);

      await ctx.choose('Delete');
      await ctx.press([right, select]);

      expect(find.text("Your account isn't allowed to do that"), findsOneWidget);
      expect(find.byType(DetailsScreen), findsOneWidget);
      await ctx.finish();
    });
  });

  group('adding to a playlist', () {
    Map<String, Object?> newAnswers() => {
      'GET /Items': (ApiRequest request) => newPage(
        request.uri.queryParameters['includeItemTypes'] == 'Playlist'
            ? const [
                _list,
                {'Id': 'theirs', 'Name': 'Theirs', 'Type': 'Playlist'},
              ]
            : const [],
      ),
      'GET /Playlists/list/Users/u1': const {'UserId': 'u1', 'CanEdit': true},
      'POST /Playlists/list/Items': 204,
      'POST /Playlists': const {'Id': 'new'},
    };

    testWidgets('lists those someone may change', (tester) async {
      final ctx = await _openMenu(tester, newFilm(1), newAnswers());

      await ctx.choose('Add to a playlist');
      expect(ctx.choices, ['New playlist', 'Sunday']);
      await ctx.choose('Sunday');

      expect(ctx.server.changes, ['POST /Playlists/list/Items?ids=m1&userId=u1']);
      expect(find.text('Added to Sunday'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('makes a new one', (tester) async {
      final ctx = await _openMenu(tester, newFilm(1), newAnswers());

      await ctx.choose('Add to a playlist');
      await ctx.choose('New playlist');
      await ctx.enter('rain');

      final created = ctx.server.to('/Playlists').single.body! as Map<String, Object?>;
      expect(created, containsPair('Name', 'rain'));
      expect(created, containsPair('Ids', ['m1']));
      expect(created, containsPair('IsPublic', false));
      await ctx.finish();
    });
  });

  testWidgets('a playlist goes on the home screen, and off it again', (tester) async {
    final ctx = await _openMenu(tester, _list, {
      'GET /Playlists/list/Items': newPage([newFilm(5), newFilm(6)]),
    });

    await ctx.choose('Show on the home screen');
    expect(find.textContaining('Now at the bottom'), findsOneWidget);
    await ctx.press([down]);
    expect(find.text('Sunday'), findsWidgets);
    expect(ctx.session.home.shelves.visible.value!.last.name, 'Sunday');

    await ctx.press([up]);
    await ctx.hold(select);
    await ctx.choose('Remove from the home screen');
    expect(ctx.session.home.shelves.visible.value!.last.name, isNot('Sunday'));
    await ctx.finish();
  });

  testWidgets('adding to a collection makes a new one', (tester) async {
    final ctx = await _openMenu(tester, newFilm(1), {
      'GET /Users/Me': _admin,
      'GET /Items': newPage(const []),
      'POST /Collections': const {'Id': 'new'},
    });

    await ctx.choose('Add to a collection');
    await ctx.choose('New collection');
    await ctx.enter('noir');

    expect(ctx.server.changes.single, allOf(contains('name=noir'), contains('ids=m1')));
    await ctx.finish();
  });

  testWidgets('something half seen can go from Continue watching', (tester) async {
    final ctx = await _openMenu(tester, newFilm(1, extra: _halfSeen), {
      'POST /UserItems/m1/UserData': <String, Object?>{},
    });

    await ctx.choose('Remove from Continue watching');

    final body = ctx.server.to('/UserItems/m1/UserData').single.body! as Map<String, Object?>;
    expect(body, {'PlaybackPositionTicks': 0});
    await ctx.finish();
  });

  testWidgets('only whoever looks after the server sees where a file is', (tester) async {
    for (final (me, isShown) in [(_admin, true), (_newMe(const {}), false)]) {
      final film = newFilm(1);
      final source = (film['MediaSources']! as List<Map<String, Object?>>).single..['Path'] = '/films/one.mkv';
      final ctx = await _openMenu(
        tester,
        {
          ...film,
          'MediaSources': [source],
        },
        {'GET /Users/Me': me},
      );

      await ctx.choose('About the file');

      expect(find.text('/films/one.mkv'), isShown ? findsOneWidget : findsNothing);
      expect(find.text('mkv'), findsOneWidget);
      await ctx.finish();
    }
  });
}
