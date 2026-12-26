import 'dart:async';

import 'package:client/components/choice_mark.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/toasts.dart';
import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/scope.dart';
import 'package:client/screens/home_shell.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import '../../../packages/core/test/fake_folder.dart';
import 'downloads_home.dart';
import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _tablet = Size(820, 1180);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

/// A library of [total] films that keeps what is done with them. Every third one is watched.
class FilmKeeper {
  FilmKeeper({this.total = 12});

  int total;
  late final played = {for (var i = 0; i < total; i += 3) 'm$i'};
  final favorites = <String>{};
  final deleted = <String>{};
  bool canDelete = true;

  /// Where they can be taken along.
  FakeTitles? titles;

  /// Lists do not say what may be deleted.
  Map<String, Object?> _film(int index, {bool isAskedFor = false}) => {
    'Id': 'm$index',
    'Name': 'Film $index',
    'Type': 'Movie',
    if (isAskedFor) ...{
      'CanDelete': canDelete,
      if (titles != null) 'MediaSources': [newFile('m$index')],
    },
    'UserData': {'Played': played.contains('m$index'), 'IsFavorite': favorites.contains('m$index')},
  };

  Object? list(ApiRequest request) {
    final asked = request.uri.queryParametersAll;
    if (asked['ids'] case final List<String> ids) {
      return newPage([for (final id in ids) _film(int.parse(id.substring(1)), isAskedFor: true)]);
    }

    final all = [
      for (var i = 0; i < total; i++)
        if (!deleted.contains('m$i') && !(asked['filters'] != null && played.contains('m$i'))) _film(i),
    ];
    final start = int.parse(asked['startIndex']?.single ?? '0');
    final limit = int.parse(asked['limit']?.single ?? '60');
    return newPage([...all.skip(start).take(limit)], total: all.length);
  }

  Map<String, Object?> get answers => {
    'GET /Items': list,
    for (var i = 0; i < total; i++) ...{
      'POST /UserPlayedItems/m$i': (ApiRequest _) => _set(played, 'm$i', isIn: true),
      'DELETE /UserPlayedItems/m$i': (ApiRequest _) => _set(played, 'm$i', isIn: false),
      'POST /UserFavoriteItems/m$i': (ApiRequest _) => _set(favorites, 'm$i', isIn: true),
      'DELETE /UserFavoriteItems/m$i': (ApiRequest _) => _set(favorites, 'm$i', isIn: false),
      'DELETE /Items/m$i': (ApiRequest _) {
        deleted.add('m$i');
        return null;
      },
    },
  };

  Map<String, Object?> _set(Set<String> marks, String id, {required bool isIn}) {
    isIn ? marks.add(id) : marks.remove(id);
    return {};
  }
}

void main() {
  late FilmKeeper films;
  setUp(() => films = FilmKeeper());

  Future<TestContext> open(
    WidgetTester tester, {
    Size? phone = _phone,
    Size? window,
    Map<String, Object?> policy = const {'EnableMediaPlayback': true},
    Map<String, Object?> answers = const {},
    String type = 'movies',
    double textScale = 1,
  }) async {
    final ctx = TestContext(tester, {
      ...films.answers,
      'GET /Users/Me': {
        'Id': 'u1',
        'Name': 'Robin',
        'Policy': {...policy},
      },
      'GET /UserViews': newPage([
        {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': type},
        {'Id': 'series', 'Name': 'Series', 'Type': 'CollectionFolder', 'CollectionType': 'tvshows'},
      ]),
      ...answers,
    });
    if (films.titles case final FakeTitles titles) {
      ctx.platform.titles = titles;
      for (var i = 0; i < films.total; i++) {
        titles.source.files['/Items/m$i/Download'] = bytesOf(4000000);
      }
    }
    await ctx.start(phone: window == null ? phone : null, window: window, edges: _edges, textScale: textScale);
    await ctx.openPlace('Films');
    if (window == null) {
      ctx.services.hands!.useFinger();
    }
    await ctx.settle();
    return ctx;
  }

  Finder film(int index) => find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.id == 'm$index');

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  Future<void> hold(TestContext ctx, Finder what) async {
    await ctx.fingers.hold(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  Future<void> begin(TestContext ctx, int index) async {
    await hold(ctx, film(index));
    await tap(ctx, find.text('Select several'));
  }

  List<String> marked(WidgetTester tester) => [
    for (final card in tester.widgetList<ItemCard>(find.byType(ItemCard)))
      if (card.isChosen ?? false) card.item.id!,
  ];

  testWidgets('holding a title and tapping others chooses them, and one tap marks them all', (tester) async {
    final ctx = await open(tester);
    expect(find.byType(ChoiceMark), findsNothing);

    await begin(ctx, 1);
    await tap(ctx, film(2));
    await tap(ctx, film(4));
    await tap(ctx, film(2));

    expect(marked(tester), ['m1', 'm4']);
    expect(find.text('2 selected'), findsOneWidget);
    expectTargets(tester);
    ctx.server.requests.clear();
    await tap(ctx, find.text('Watched'));

    expect(ctx.server.changes, unorderedEquals(['POST /UserPlayedItems/m1', 'POST /UserPlayedItems/m4']));
    expect(find.text('2 marked as watched'), findsOneWidget);
    expect(find.byType(ChoiceMark), findsNothing);
    expect(films.played, containsAll(['m1', 'm4']));
    await ctx.finish();
  });

  testWidgets('one word brings back what was, and goes after a while', (tester) async {
    final ctx = await open(tester);
    await begin(ctx, 1);
    await tap(ctx, find.text('Favourite'));
    expect(find.text('1 added to your favourites'), findsOneWidget);

    await tap(ctx, find.text('Undo'));

    expect(films.favorites, isEmpty);
    expect(find.text('Undo'), findsNothing);
    expect(ctx.services.toasts.shown.value.single.text, 'It is as it was before');

    await begin(ctx, 1);
    await tap(ctx, find.text('Favourite'));
    await ctx.settle(undoDuration);
    expect(find.text('Undo'), findsNothing);
    expect(films.favorites, {'m1'});
    await ctx.finish();
  });

  testWidgets('with a screen reader the word to undo it stays', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      accessibleNavigation: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final ctx = await open(tester);
    await begin(ctx, 1);
    await tap(ctx, find.text('Favourite'));

    await ctx.settle(undoDuration * 3);
    await tap(ctx, find.text('Undo'));

    expect(films.favorites, isEmpty);
    await ctx.finish();
  });

  testWidgets('a button says what all of them are, and takes that back', (tester) async {
    final ctx = await open(tester);
    await begin(ctx, 0);
    await tap(ctx, film(3));
    ctx.server.requests.clear();

    await tap(ctx, find.text('Watched'));

    expect(ctx.server.changes, unorderedEquals(['DELETE /UserPlayedItems/m0', 'DELETE /UserPlayedItems/m3']));
    expect(find.text('2 marked as unwatched'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('Back, the cross and taking out the last one end it, and open nothing', (tester) async {
    final ctx = await open(tester);
    for (final end in [ctx.back, () => tap(ctx, find.byIcon(AppIcons.close)), () => tap(ctx, film(1))]) {
      await begin(ctx, 1);
      expect(marked(tester), ['m1']);

      await end();
      await ctx.settle();

      expect(find.byType(ChoiceMark), findsNothing);
      expect(film(1), findsOneWidget);
    }
    await ctx.finish();
  });

  testWidgets('what was chosen stays while someone is at another place, and Back is not kept there', (tester) async {
    final ctx = await open(tester);
    await begin(ctx, 1);

    await tap(ctx, find.descendant(of: find.byType(PlacesBar), matching: find.text('Search')));
    await ctx.back();
    await ctx.settle();
    await ctx.openPlace('Films');

    expect(marked(tester), ['m1']);
    await ctx.finish();
  });

  testWidgets('all of a long list are chosen, also those that nobody has scrolled to', (tester) async {
    films.total = 150;
    final ctx = await open(tester);
    await begin(ctx, 1);

    await tap(ctx, find.text('Select all'));
    expect(find.text('150 selected'), findsOneWidget);
    await tap(ctx, find.text('Select none'));
    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('Watched'), findsNothing);
    await ctx.fingers.throwAcross(const Offset(200, 600), const Offset(200, 200));
    await ctx.settle(const Duration(seconds: 5));
    final cards = find.byType(ItemCard);
    final far = tester
        .widgetList<ItemCard>(cards)
        .firstWhere((card) => tester.getCenter(find.byWidget(card)).dy > 250)
        .item
        .id!;
    await tap(ctx, film(int.parse(far.substring(1))));

    expect(marked(tester), [far]);
    await ctx.finish();
  });

  testWidgets('nothing is chosen that a filter has taken away, and another order changes nothing', (tester) async {
    final ctx = await open(tester);
    await begin(ctx, 1);
    await tap(ctx, find.text('Select all'));

    await tap(ctx, find.text('Name'));
    await tap(ctx, find.text('Recently added'));
    expect(find.text('12 selected'), findsOneWidget);
    expect(find.text('Select none'), findsOneWidget);

    await tap(ctx, find.byIcon(AppIcons.filter));
    await tap(ctx, find.text('Watched and favourites'));
    await tap(ctx, find.text('Unwatched'));
    await ctx.back();
    await ctx.back();

    expect(find.text('0 selected'), findsOneWidget);
    await tap(ctx, find.text('Select all'));
    expect(find.text('8 selected'), findsOneWidget);
    expect(marked(tester), isNot(contains('m0')));
    await ctx.finish();
  });

  testWidgets('says that there is a limit to all', (tester) async {
    films.total = batchLimit + 1;
    final ctx = await open(tester);
    await begin(ctx, 1);

    await tap(ctx, find.text('Select all'));

    expect(find.text('$batchLimit selected'), findsOneWidget);
    expect(ctx.services.toasts.shown.value.single.text, startsWith('The first $batchLimit are selected'));
    await ctx.finish();
  });

  testWidgets('those that failed stay chosen', (tester) async {
    final ctx = await open(tester, answers: {'POST /UserPlayedItems/m2': 403});
    await begin(ctx, 1);
    await tap(ctx, film(2));

    await tap(ctx, find.text('Watched'));

    expect(marked(tester), ['m2']);
    expect(
      ctx.services.toasts.shown.value.single.text,
      "1 could not be changed. Your account isn't allowed to do that",
    );
    expect(films.played, contains('m1'));
    await ctx.finish();
  });

  testWidgets('what went through can be undone when others failed', (tester) async {
    final ctx = await open(tester, answers: {'POST /UserPlayedItems/m2': 403});
    await begin(ctx, 1);
    await tap(ctx, film(2));
    await tap(ctx, find.text('Watched'));
    expect(find.text('1 marked as watched'), findsOneWidget);
    expectTargets(tester);

    await tap(ctx, find.text('Undo'));

    expect(films.played, isNot(contains('m1')));
    expect(find.text('Undo'), findsNothing);
    expect(marked(tester), ['m2']);
    await ctx.finish();
  });

  testWidgets('trying again leaves only what that did to be undone', (tester) async {
    final answers = <String, Object?>{'POST /UserFavoriteItems/m2': 403};
    final ctx = await open(tester, answers: answers);
    await begin(ctx, 1);
    await tap(ctx, film(2));
    await tap(ctx, find.text('Favourite'));
    ctx.server.answers['POST /UserFavoriteItems/m2'] = films.answers['POST /UserFavoriteItems/m2'];

    await ctx.settle(undoDuration ~/ 2);
    await tap(ctx, find.text('Favourite'));
    await ctx.settle(undoDuration ~/ 2 + const Duration(seconds: 1));

    expect(find.text('1 added to your favourites'), findsOneWidget);
    await tap(ctx, find.text('Undo'));
    expect(films.favorites, {'m1'});
    await ctx.finish();
  });

  testWidgets('without the server all stay chosen, and it says why', (tester) async {
    final ctx = await open(tester, answers: {'POST /UserPlayedItems/m1': const ServerUnreachable('')});
    await begin(ctx, 1);

    await tap(ctx, find.text('Watched'));

    expect(marked(tester), ['m1']);
    expect(ctx.services.toasts.shown.value.single.text, "1 could not be changed. Can't reach your server");
    await ctx.finish();
  });

  testWidgets('says how far it is once it takes long, and can be stopped', (tester) async {
    final held = [for (var i = 0; i < 12; i++) Completer<Object?>()];
    final ctx = await open(tester, answers: {for (var i = 0; i < 12; i++) 'POST /UserFavoriteItems/m$i': held[i]});
    await begin(ctx, 0);
    await tap(ctx, find.text('Select all'));
    ctx.server.requests.clear();
    await tap(ctx, find.text('Favourite'));
    expect(ctx.server.changes, hasLength(batchLanes));
    held[0].complete(<String, Object?>{});
    await ctx.settle();
    expect(find.text('1 of 12'), findsOneWidget);

    await tap(ctx, film(1));
    await tap(ctx, find.text('Stop'));
    for (final answer in held.skip(1)) {
      answer.complete(<String, Object?>{});
    }
    await ctx.settle();

    expect(find.text('5 added to your favourites'), findsOneWidget);
    expect(ctx.server.changes, hasLength(batchLanes + 1));
    expect(find.byType(ChoiceMark), findsNothing);
    await ctx.finish();
  });

  testWidgets('puts them into a playlist, and out again', (tester) async {
    var entries = ['x'];
    final ctx = await open(
      tester,
      answers: {
        'GET /Playlists/p/Users/u1': {'CanEdit': true},
        'GET /Playlists/p': (ApiRequest _) => {'ItemIds': entries},
        'POST /Playlists/p/Items': (ApiRequest request) {
          entries = [...entries, ...request.uri.queryParametersAll['ids']!];
          return null;
        },
        'DELETE /Playlists/p/Items': (ApiRequest request) {
          entries = [...entries.where((id) => !request.uri.queryParametersAll['entryIds']!.contains(id))];
          return null;
        },
        'GET /Items': (ApiRequest request) => request.uri.queryParameters['includeItemTypes'] == 'Playlist'
            ? newPage([
                {'Id': 'p', 'Name': 'Winter', 'Type': 'Playlist'},
              ])
            : films.list(request),
      },
    );
    await begin(ctx, 2);
    await tap(ctx, film(1));

    await tap(ctx, find.text('Playlist'));
    await tap(ctx, find.text('Winter'));

    expect(entries, ['x', 'm2', 'm1']);
    expect(find.text('Added to Winter'), findsOneWidget);
    await tap(ctx, find.text('Undo'));
    expect(entries, ['x']);
    await ctx.finish();
  });

  group('more', () {
    testWidgets('has nothing in it for someone who may do no more, so it is not there', (tester) async {
      final ctx = await open(tester);
      await begin(ctx, 1);

      expect(find.text('Playlist'), findsOneWidget);
      expect(find.text('More'), findsNothing);
      await ctx.finish();
    });

    const mayDelete = {'EnableMediaPlayback': true, 'EnableContentDeletion': true};

    testWidgets('deletes after a question', (tester) async {
      final ctx = await open(tester, policy: mayDelete);
      await begin(ctx, 1);
      await tap(ctx, film(2));

      await tap(ctx, find.text('More'));
      expect(ctx.choices, ['Delete']);
      await tap(ctx, find.text('Delete'));
      expect(find.text('Delete 2 titles?'), findsOneWidget);
      await tap(ctx, find.text('Keep'));
      expect(films.deleted, isEmpty);
      expect(marked(tester), ['m1', 'm2']);
      await tap(ctx, find.text('More'));
      await tap(ctx, find.text('Delete'));
      await tap(ctx, find.text('Delete'));

      expect(films.deleted, {'m1', 'm2'});
      expect(film(1), findsNothing);
      expect(find.text('Undo'), findsNothing);
      expect(ctx.services.toasts.shown.value.single.text, '2 deleted');
      await ctx.finish();
    });

    testWidgets('says so when the server lets this person delete none of them', (tester) async {
      films.canDelete = false;
      final ctx = await open(tester, policy: mayDelete);
      await begin(ctx, 1);

      await tap(ctx, find.text('More'));

      expect(ctx.choices, ['There is nothing else to do with these']);
      await ctx.finish();
    });

    testWidgets('has what a keeper of the server does', (tester) async {
      final ctx = await open(tester, policy: const {'IsAdministrator': true, 'EnableContentDeletion': true});
      await begin(ctx, 1);
      await tap(ctx, find.text('More'));
      expect(ctx.choices, ['Add to a collection', 'Refresh information', 'Delete']);
      await ctx.back();
      await ctx.settle();
      await tap(ctx, film(2));
      await tap(ctx, find.text('More'));
      expect(ctx.choices, ['Add to a collection', 'Join as versions of one title', 'Refresh information', 'Delete']);

      ctx.server.answers['POST /Videos/MergeVersions'] = 204;
      ctx.server.requests.clear();
      await tap(ctx, find.text('Join as versions of one title'));
      await tap(ctx, find.text('Join as versions of one title'));

      expect(ctx.server.changes, ['POST /Videos/MergeVersions?ids=m1&ids=m2']);
      expect(find.byType(ChoiceMark), findsNothing);
      await ctx.finish();
    });

    group('to take along', () {
      late FakeTitles titles;
      setUp(() {
        titles = FakeTitles();
        films.titles = titles;
      });

      Future<TestContext> take(WidgetTester tester, {String how = 'Download'}) async {
        final ctx = await open(tester);
        await begin(ctx, 1);
        await tap(ctx, film(2));
        await tap(ctx, find.text('More'));
        await tap(ctx, find.text(how));
        return ctx;
      }

      testWidgets('says once that they come, and nothing is chosen any more', (tester) async {
        final ctx = await take(tester);
        expect(find.text('On its way'), findsOneWidget);
        expect(find.text('2 titles'), findsOneWidget);
        expect(find.byType(ChoiceMark), findsNothing);
        expect(ctx.session.here!.wishes.map((wish) => wish.item.id), ['m1', 'm2']);

        await ctx.settle(const Duration(seconds: 2));
        expect(ctx.session.here!.titles, hasLength(2));
        await ctx.finish();
      });

      testWidgets('asks first for whoever wants another quality', (tester) async {
        final ctx = await take(tester, how: 'Download as…');
        expect(find.text('As it is on your server'), findsOneWidget);
        expect(ctx.session.here!.wishes, isEmpty);
        await tap(ctx, find.text('Download 8 MB'));
        expect(find.byType(ChoiceMark), findsNothing);
        expect(ctx.session.here!.wishes, hasLength(2));
        await ctx.settle(const Duration(seconds: 2));
        await ctx.finish();
      });

      testWidgets('leaves them chosen when somebody thinks better of it', (tester) async {
        // Not enough for both.
        titles.folder.space = roomToKeep + 1000;
        final ctx = await take(tester);
        expect(find.textContaining('are free here'), findsOneWidget);
        await ctx.back();
        await ctx.settle();
        expect(marked(tester), ['m1', 'm2']);
        expect(ctx.session.here!.wishes, isEmpty);
        await ctx.finish();
      });
    });
  });

  testWidgets('the foot goes with the list that it belongs to', (tester) async {
    final ctx = await open(tester);
    await begin(ctx, 1);
    await tap(ctx, find.text('Suggestions'));
    expect(find.text('1 selected'), findsNothing);

    await ctx.back();
    await ctx.settle();
    await ctx.finish();
  });

  testWidgets('the tools of a list have it too, with nothing chosen yet', (tester) async {
    final ctx = await open(tester);
    await tap(ctx, find.byIcon(AppIcons.more));
    await tap(ctx, find.text('Select several'));
    expect(find.text('0 selected'), findsOneWidget);

    await tap(ctx, film(2));

    expect(marked(tester), ['m2']);
    await ctx.finish();
  });

  testWidgets('messages and the end of the list stay above the foot', (tester) async {
    films.total = 60;
    final ctx = await open(tester);
    await begin(ctx, 1);
    ctx.services.toasts.show(const Toast('Something happened'));
    await ctx.settle();

    final foot = tester.getRect(find.text('1 selected')).top;
    expect(tester.getRect(find.text('Something happened')).bottom, lessThan(foot));
    for (var i = 0; i < 6; i++) {
      await ctx.fingers.throwAcross(const Offset(200, 500), const Offset(200, 100));
      await ctx.settle();
    }
    expect(tester.getRect(film(59)).bottom, lessThan(foot));
    await ctx.finish();
  });

  for (final (name, size, scale) in [
    ('a small phone', const Size(360, 640), 1.0),
    ('the smallest one', const Size(320, 568), 1.0),
    ('a phone on its side', const Size(844, 390), 1.0),
    ('a tablet', _tablet, 1.0),
    ('large texts', _phone, 2.0),
  ]) {
    testWidgets('has room on $name', (tester) async {
      final ctx = await open(
        tester,
        phone: size,
        textScale: scale,
        policy: const {'IsAdministrator': true, 'EnableContentDeletion': true},
      );
      await begin(ctx, 1);

      expect(find.text('1 selected'), findsOneWidget);
      expectTargets(tester);
      await ctx.finish();
    });
  }

  group('music', () {
    Future<TestContext> openMusic(WidgetTester tester) async {
      final music = MusicServer();
      final ctx = TestContext(tester, {
        ...music.all(),
        for (final id in ['s1', 's3', 'al1']) 'POST /UserFavoriteItems/$id': <String, Object?>{},
      });
      await ctx.start(phone: _tablet, edges: _edges);
      await ctx.openPlace('Music');
      ctx.services.hands!.useFinger();
      await ctx.settle();
      return ctx;
    }

    testWidgets('songs are chosen, and none of them plays', (tester) async {
      final ctx = await openMusic(tester);
      await tap(ctx, find.text('Songs'));

      await hold(ctx, find.text('Song 1'));
      await tap(ctx, find.text('Select several'));
      await tap(ctx, find.text('Song 3'));
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.byType(ChoiceMark), findsAtLeast(3));
      ctx.server.requests.clear();
      await tap(ctx, find.text('Add to favourites'));

      expect(ctx.server.changes, unorderedEquals(['POST /UserFavoriteItems/s1', 'POST /UserFavoriteItems/s3']));
      expect(SessionScope.of(tester.element(find.byType(HomeShell))).player.isIdle, isTrue);
      await ctx.finish();
    });

    testWidgets('albums are chosen, and nobody asks whether they were watched', (tester) async {
      final ctx = await openMusic(tester);
      await tap(ctx, find.text('Albums'));

      await hold(ctx, find.text('Harbour').first);
      await tap(ctx, find.text('Select several'));

      expect(marked(tester), ['al1']);
      expect(find.text('Mark as watched'), findsNothing);
      expect(find.text('Add to a playlist'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('at a desk', () {
    const window = Size(1280, 800);

    testWidgets('keys choose, go to the foot at the end of the list, and undo there', (tester) async {
      final ctx = await open(tester, window: window);
      await ctx.press([right]);
      await ctx.hold(select);
      await ctx.choose('Select several');
      await ctx.press([right, select]);
      expect(marked(tester), ['m1', 'm2']);

      ctx.server.requests.clear();
      await ctx.press([down, down, down, right, select]);
      expect(ctx.server.changes, unorderedEquals(['POST /UserPlayedItems/m1', 'POST /UserPlayedItems/m2']));
      await ctx.press([select]);

      expect(films.played, isNot(contains('m1')));
      expect(find.text('Undo'), findsNothing);
      // The keys are back in the list.
      await ctx.press([select]);
      expect(ctx.server.requests.last.uri.path, startsWith('/Items/m'));
      await ctx.finish();
    });

    testWidgets('holding while others are chosen opens the menu of all of them', (tester) async {
      final ctx = await open(tester, window: window);
      await ctx.hold(select);
      await ctx.choose('Select several');
      await ctx.press([right]);

      await ctx.hold(select);

      expect(find.text('2 selected'), findsWidgets);
      expect(ctx.choices, ['Mark as watched', 'Add to favourites', 'Add to a playlist']);
      await ctx.finish();
    });

    testWidgets('Ctrl and a click choose at once', (tester) async {
      final ctx = await open(tester, window: window);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(film(1), kind: PointerDeviceKind.mouse);
      await tester.tap(film(2), kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await ctx.settle();

      expect(marked(tester), ['m1', 'm2']);
      await ctx.finish();
    });

    testWidgets('each word to undo has its own time, however people chose', (tester) async {
      final ctx = await open(tester, window: window);
      Future<void> like(int index) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(film(index), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await ctx.settle();
        await tester.tap(find.text('Favourite'), kind: PointerDeviceKind.mouse);
        await ctx.settle();
      }

      await like(1);
      await ctx.settle(undoDuration * 0.6);
      await like(2);
      await ctx.settle(undoDuration * 0.6);
      await tester.tap(find.text('Undo'), kind: PointerDeviceKind.mouse);
      await ctx.settle();

      expect(films.favorites, {'m1'});
      await ctx.finish();
    });
  });

  testWidgets('a TV does not offer it', (tester) async {
    final ctx = TestContext(tester, {
      ...films.answers,
      'GET /UserViews': newPage([
        {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
      ]),
    });
    await ctx.start();
    await ctx.openPlace('Films');
    await ctx.press([down]);

    await ctx.hold(select);

    expect(ctx.choices, isNot(contains('Select several')));
    expect(ctx.choices, contains('Add to a playlist'));
    await ctx.finish();
  });
}
