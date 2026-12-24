import 'dart:async';

import 'package:client/components/row_list.dart';
import 'package:client/components/row_pull.dart';
import 'package:client/screens/details/playlist_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/title_sheet.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

const _playlist = <String, Object?>{'Id': 'list', 'Name': 'Sunday', 'Type': 'Playlist', 'CanDelete': true};

/// Opens a playlist with films one to three, which anyone in [answers] can change under it.
Future<TestContext> _open(
  WidgetTester tester, {
  List<int> films = const [1, 2, 3],
  bool canEdit = true,
  Map<String, Object?> answers = const {},
}) => TestContext.onPageOf(tester, _playlist, {
  'GET /Playlists/list/Items': (ApiRequest request) {
    final start = int.parse(request.uri.queryParameters['startIndex'] ?? '0');
    return newPage([for (final film in films.skip(start)) newFilm(film)], total: films.length);
  },
  if (canEdit) ...{
    'GET /Playlists/list/Users/u1': const {'UserId': 'u1', 'CanEdit': true},
    'GET /Playlists/list/Users': const <Object?>[],
    'GET /Playlists/list': {
      'OpenAccess': false,
      'Shares': const <Object?>[],
      'ItemIds': [for (final film in films) 'm$film'],
    },
  },
  ...answers,
});

List<PictureRow> _rows(WidgetTester tester) => tester.widgetList<PictureRow>(find.byType(PictureRow)).toList();

List<String> _titles(WidgetTester tester) => [for (final row in _rows(tester)) row.title];

String _focused(WidgetTester tester) => _rows(tester).singleWhere((row) => row.isFocused).title;

void main() {
  testWidgets('plays on from the entry that is selected', (tester) async {
    final ctx = await _open(tester);

    await ctx.press([down, select]);

    expect(find.byType(PlayerScreen), findsOneWidget);
    expect((ctx.server.to('/Sessions/Playing').single.body! as Map<String, Object?>)['ItemId'], 'm2');
    await ctx.finish();
  });

  testWidgets('goes back to the entry before the one that was selected', (tester) async {
    final ctx = await _open(tester);

    await ctx.press([down, select]);
    await ctx.press([LogicalKeyboardKey.mediaTrackPrevious]);

    expect((ctx.server.to('/Sessions/Playing').last.body! as Map<String, Object?>)['ItemId'], 'm1');
    await ctx.finish();
  });

  testWidgets('plays a song at once, with those around it in the queue', (tester) async {
    final rest = Completer<Object?>();
    final playlist = {..._playlist, 'MediaType': 'Audio'};
    final ctx = await TestContext.onPageOf(tester, playlist, {
      ...MusicServer(songs: 5).all()..remove('GET /Items/Latest'),
      'GET /Playlists/list/Items': (ApiRequest request) =>
          newPage([for (var i = 1; i <= 60; i++) newSong(i)], total: 90),
    });
    ctx.server.answers['GET /Playlists/list/Items'] = rest;

    await ctx.press([down, down, select]);

    expect(ctx.session.music.song.value?.id, 's3');
    rest.complete(newPage([for (var i = 61; i <= 90; i++) newSong(i)], total: 90));
    await ctx.settle();
    final QueueState(:entries, :index) = ctx.session.player.queue.state.value;
    expect([for (final entry in entries) entry.item.id], [for (var i = 1; i <= 90; i++) 's$i']);
    expect(index, 2);
    await ctx.finish();
  });

  testWidgets('plays from the song that is selected on the home screen', (tester) async {
    final ctx = TestContext(tester, {
      ...MusicServer().all(),
      'GET /Items/Latest': const <Object?>[],
      'GET /Items/list': _playlist,
      'GET /Playlists/list/Items': newPage([for (var i = 1; i <= 3; i++) newSong(i)]),
    });
    await ctx.start();
    ctx.session.home.rows.pin(const BaseItemDto(_playlist));
    await ctx.settle();

    await ctx.press([down, left, right, select]);

    final QueueState(:entries, :index) = ctx.session.player.queue.state.value;
    expect([for (final entry in entries) entry.item.id], ['s1', 's2', 's3']);
    expect(index, 1);
    await ctx.finish();
  });

  testWidgets('plays from the start with the play key on the buttons', (tester) async {
    final ctx = await _open(tester);

    await ctx.press([down, left, LogicalKeyboardKey.mediaPlayPause]);

    expect((ctx.server.to('/Sessions/Playing').single.body! as Map<String, Object?>)['ItemId'], 'm1');
    await ctx.finish();
  });

  testWidgets('moves an entry, and stays on it', (tester) async {
    final films = [1, 2, 3];
    final ctx = await _open(
      tester,
      films: films,
      answers: {
        'POST /Playlists/list/Items/m1/Move/2': (ApiRequest _) => films
          ..remove(1)
          ..add(1),
      },
    );

    await ctx.hold(select);
    await ctx.choose('Move');
    await ctx.press([down, down]);
    expect(_titles(tester), ['Film 2', 'Film 3', 'Film 1']);
    expect(ctx.server.changes, isEmpty);
    await ctx.press([select]);

    expect(ctx.server.changes, ['POST /Playlists/list/Items/m1/Move/2']);
    expect(_titles(tester), ['Film 2', 'Film 3', 'Film 1']);
    expect(_focused(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('sends an entry to either end of a long list', (tester) async {
    final films = [for (var i = 1; i <= 40; i++) i];
    final ctx = await _open(
      tester,
      films: films,
      answers: {
        'POST /Playlists/list/Items/m1/Move/39': (ApiRequest _) => films
          ..remove(1)
          ..add(1),
      },
    );

    await ctx.hold(select);
    expect(ctx.choices, isNot(contains('Move to the top')));
    await ctx.choose('Move to the end');

    expect(ctx.server.changes, ['POST /Playlists/list/Items/m1/Move/39']);
    expect(_focused(tester), 'Film 1');
    await ctx.press([up]);
    expect(_focused(tester), 'Film 40');
    await ctx.finish();
  });

  group('an entry selected while the server is still moving it', () {
    /// Moves the first of three to the end, and selects it before the server has [answered] that.
    Future<TestContext> playMoved(WidgetTester tester, Completer<Object?> answered, {required bool isMusic}) async {
      final order = [1, 2, 3];
      final prefix = isMusic ? 's' : 'm';
      final ctx = await TestContext.onPageOf(
        tester,
        {..._playlist, if (isMusic) 'MediaType': 'Audio'},
        {
          ...MusicServer(songs: 5).all()..remove('GET /Items/Latest'),
          'GET /Playlists/list/Users/u1': const {'UserId': 'u1', 'CanEdit': true},
          'GET /Playlists/list/Users': const <Object?>[],
          'GET /Playlists/list/Items': (ApiRequest _) =>
              newPage([for (final i in order) isMusic ? newSong(i) : newFilm(i)], total: order.length),
          'GET /Playlists/list': (ApiRequest _) => {
            'ItemIds': [for (final i in order) '$prefix$i'],
          },
          'POST /Playlists/list/Items/${prefix}1/Move/2': answered,
        },
      );
      unawaited(answered.future.then((_) => order..setAll(0, [2, 3, 1]), onError: (_) => order));
      await ctx.hold(select);
      await ctx.choose('Move');
      await ctx.press([down, down, select]);
      await ctx.press([select]);
      return ctx;
    }

    List<String?> queued(TestContext ctx) => [
      for (final entry in ctx.session.player.queue.state.value.entries) entry.item.id,
    ];

    String? playing(TestContext ctx) => ctx.session.player.state.value.item?.id;

    for (final isMusic in [true, false]) {
      final what = isMusic ? 'song' : 'film';
      final id = isMusic ? 's1' : 'm1';

      testWidgets('plays once it is there, in the new order: a $what', (tester) async {
        final moving = Completer<Object?>();
        final ctx = await playMoved(tester, moving, isMusic: isMusic);
        expect(playing(ctx), isNull);

        moving.complete(const <String, Object?>{});
        await ctx.settle();

        expect(playing(ctx), id);
        expect(queued(ctx), isMusic ? ['s2', 's3', 's1'] : ['m2', 'm3', 'm1']);
        await ctx.finish();
      });

      testWidgets('plays where it was when the server refuses: a $what', (tester) async {
        final moving = Completer<Object?>();
        final ctx = await playMoved(tester, moving, isMusic: isMusic);

        moving.completeError(const RequestRejected(403, ''));
        await ctx.settle();

        expect(playing(ctx), id);
        expect(queued(ctx), isMusic ? ['s1', 's2', 's3'] : ['m1', 'm2', 'm3']);
        await ctx.finish();
      });
    }

    testWidgets('plays no more after someone has left', (tester) async {
      final moving = Completer<Object?>();
      final ctx = await playMoved(tester, moving, isMusic: true);

      await ctx.back();
      moving.complete(const <String, Object?>{});
      await ctx.settle();

      expect(playing(ctx), isNull);
      await ctx.finish();
    });
  });

  testWidgets('moves nothing when someone else changed the list meanwhile', (tester) async {
    final films = [1, 2, 3];
    final ctx = await _open(tester, films: films);
    await ctx.hold(select);

    films.remove(1);
    ctx.socket.emit(SessionMessageType.libraryChanged, {
      'ItemsUpdated': ['list'],
    });
    await ctx.settle(const Duration(seconds: 20));
    expect(_titles(tester), ['Film 2', 'Film 3']);
    await ctx.choose('Move');
    await ctx.press([down, select]);

    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(ctx.server.changes, isEmpty);
    await ctx.finish();
  });

  testWidgets('puts an entry back with Back, or when the server refuses', (tester) async {
    final ctx = await _open(tester, answers: {'POST /Playlists/list/Items/m1/Move/1': 403});
    await ctx.hold(select);
    await ctx.choose('Move');
    await ctx.press([down]);

    await ctx.back();
    expect(find.byType(PlaylistScreen), findsOneWidget);
    expect(_titles(tester), ['Film 1', 'Film 2', 'Film 3']);
    expect(_focused(tester), 'Film 1');
    await ctx.hold(select);
    await ctx.choose('Move');
    await ctx.press([down, select]);

    expect(find.text("Your account isn't allowed to do that"), findsOneWidget);
    expect(_titles(tester), ['Film 1', 'Film 2', 'Film 3']);
    expect(_focused(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('goes on to the next entry when one is removed, and to the buttons after the last', (tester) async {
    final films = [1, 2];
    final ctx = await _open(
      tester,
      films: films,
      answers: {
        'DELETE /Playlists/list/Items': (ApiRequest request) =>
            films.removeWhere((film) => 'm$film' == request.uri.queryParameters['entryIds']),
      },
    );

    await ctx.hold(select);
    await ctx.choose('Remove from this playlist');
    expect(_focused(tester), 'Film 2');
    await ctx.hold(select);
    await ctx.choose('Remove from this playlist');

    expect(find.textContaining('Nothing in it yet'), findsOneWidget);
    await ctx.press([select]);
    expect(ctx.choices, contains('Delete'));
    await ctx.finish();
  });

  testWidgets('cannot be changed by someone who may only see it', (tester) async {
    final ctx = await _open(tester, canEdit: false);

    await ctx.hold(select);
    expect(ctx.choices, contains('Play from here'));
    expect(ctx.choices, isNot(anyOf(contains('Move'), contains('Remove from this playlist'))));
    await ctx.back();
    await ctx.press([left, down, down, select]);

    expect(ctx.choices, isNot(anyOf(contains('Rename'), contains('Who can see it'))));
    await ctx.finish();
  });

  testWidgets('gets another name', (tester) async {
    final ctx = await _open(tester, answers: {'POST /Playlists/list': 204});
    await ctx.press([left, down, down, select]);

    await ctx.choose('Rename');
    await ctx.enter('s');

    expect(ctx.server.requests.where((request) => request.method == 'POST').last.body, {'Name': 'Sundays'});
    await ctx.finish();
  });

  testWidgets('is shared with everyone, or with one person', (tester) async {
    final ctx = await _open(
      tester,
      answers: {
        'POST /Playlists/list': 204,
        'GET /Users': const [
          {'Id': 'u1', 'Name': 'Zed'},
          {'Id': 'u2', 'Name': 'Amy'},
        ],
      },
    );
    await ctx.press([left, down, down, select]);
    await ctx.choose('Who can see it');
    expect(find.text('Zed'), findsNothing);

    await ctx.press([select]);
    expect(ctx.server.to('/Playlists/list').last.method, 'GET');
    await ctx.press([down, select]);
    await ctx.choose('Can see and change it');

    final sent = [
      for (final request in ctx.server.to('/Playlists/list'))
        if (request.method == 'POST') request.body,
    ];
    expect(sent, [
      {'IsPublic': true},
      {
        'Users': [
          {'UserId': 'u2', 'CanEdit': true},
        ],
      },
    ]);
    await ctx.finish();
  });

  group('on a phone', () {
    Future<TestContext> onPhone(
      WidgetTester tester, {
      int films = 5,
      bool canEdit = true,
      Map<String, Object?> answers = const {},
    }) async {
      final order = [for (var i = 1; i <= films; i++) i];
      final ctx = TestContext(tester, {
        'GET /Items/list': _playlist,
        'GET /Playlists/list/Items': (ApiRequest request) {
          final start = int.parse(request.uri.queryParameters['startIndex'] ?? '0');
          return newPage([for (final film in order.skip(start)) newFilm(film)], total: films);
        },
        if (canEdit) ...{
          'GET /Playlists/list/Users/u1': const {'UserId': 'u1', 'CanEdit': true},
          'GET /Playlists/list/Users': const <Object?>[],
          'GET /Playlists/list': {
            'OpenAccess': false,
            'Shares': const <Object?>[],
            'ItemIds': [for (final film in order) 'm$film'],
          },
        },
        ...answers,
      });
      await ctx.start(phone: const Size(390, 844), edges: const EdgeInsets.only(top: 47, bottom: 34));
      ctx.services.hands!.useFinger();
      openItem(tester.element(find.byType(HomeShell)), const BaseItemDto(_playlist));
      await ctx.settle();
      await ctx.fingers.pull(const Offset(100, 700), const Offset(100, 400));
      await ctx.settle();
      return ctx;
    }

    Offset gripOf(WidgetTester tester, String title) =>
        tester.getCenter(find.descendant(of: _lineOf(title), matching: find.byType(RowGrip)));

    List<String> moves(TestContext ctx) => [
      for (final request in ctx.server.requests)
        if (request.uri.path.contains('/Move/')) request.uri.path,
    ];

    testWidgets('a title is pulled to another place by its grip, and lies under the finger on the way', (tester) async {
      final moved = Completer<Object?>();
      final ctx = await onPhone(tester, answers: {'POST /Playlists/list/Items/m2/Move/3': moved});
      final from = gripOf(tester, 'Film 2');
      final to = gripOf(tester, 'Film 4');
      final offset = tester.getTopLeft(find.text('Film 1')).dy;

      await ctx.fingers.pull(
        from,
        to,
        meanwhile: () async {
          final lifted = tester.widgetList<PictureRow>(find.byType(PictureRow)).singleWhere((row) => row.isLifted);
          expect(lifted.title, 'Film 2');
          expect(tester.getCenter(find.text('Film 2')).dy, moreOrLessEquals(to.dy, epsilon: 30));
          expect(find.text('Up and down to move it, then choose it again to put it there'), findsNothing);
          expect(moves(ctx), isEmpty);
        },
      );
      await tester.pump();
      expect(_inOrder(tester), ['Film 1', 'Film 3', 'Film 4', 'Film 2', 'Film 5']);
      moved.complete(204);
      await ctx.settle();

      expect(moves(ctx), ['/Playlists/list/Items/m2/Move/3']);
      expect(tester.getTopLeft(find.text('Film 1')).dy, offset, reason: 'the list stays where it is');
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('a grip that is only touched moves nothing', (tester) async {
      final ctx = await onPhone(tester);

      await ctx.fingers.tap(gripOf(tester, 'Film 2'));
      await ctx.settle();
      await ctx.fingers.hold(gripOf(tester, 'Film 2'));
      await ctx.settle();

      expect(moves(ctx), isEmpty);
      expect(find.byType(TitleSheet), findsNothing);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(_rows(tester).where((row) => row.isLifted), isEmpty);
      await ctx.finish();
    });

    testWidgets('a long list goes on under a finger at its edge', (tester) async {
      final ctx = await onPhone(tester, films: 60);
      final from = gripOf(tester, 'Film 2');

      await ctx.fingers.pull(
        from,
        Offset(from.dx, 800),
        meanwhile: () async {
          await ctx.settle(const Duration(seconds: 3));
          final lifted = tester.widgetList<PictureRow>(find.byType(PictureRow)).singleWhere((row) => row.isLifted);
          expect(lifted.title, 'Film 2');
          expect(find.text('Film 1'), findsNothing);
        },
      );
      await ctx.settle();

      expect(int.parse(moves(ctx).single.split('/').last), greaterThan(12));
      await ctx.finish();
    });

    testWidgets('it goes back when the server refuses', (tester) async {
      final ctx = await onPhone(tester, answers: {'POST /Playlists/list/Items/m2/Move/2': 403});

      await ctx.fingers.pull(gripOf(tester, 'Film 2'), gripOf(tester, 'Film 3'));
      await ctx.settle();

      expect(_inOrder(tester).take(3), ['Film 1', 'Film 2', 'Film 3']);
      await ctx.finish();
    });

    testWidgets('it goes with two taps for whoever cannot pull', (tester) async {
      final ctx = await onPhone(tester, answers: {'POST /Playlists/list/Items/m2/Move/3': 204});
      await ctx.fingers.hold(tester.getCenter(find.text('Film 2')));
      await ctx.settle();
      await ctx.fingers.tap(tester.getCenter(find.text('Move')));
      await ctx.settle();
      expect(find.text('Choose the place where it should go'), findsOneWidget);

      await ctx.fingers.tap(tester.getCenter(find.text('Film 4')));
      await ctx.settle();

      expect(moves(ctx), ['/Playlists/list/Items/m2/Move/3']);
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('there are no grips for someone who may only see it', (tester) async {
      final ctx = await onPhone(tester, canEdit: false);

      expect(find.text('Film 2'), findsOneWidget);
      expect(find.byType(RowGrip), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('there are no grips without fingers', (tester) async {
    final ctx = await _open(tester);

    expect(find.byType(RowGrip), findsNothing);
    await ctx.finish();
  });
}

/// The row with that title and its grip.
Finder _lineOf(String title) => find.ancestor(of: find.text(title), matching: find.byType(Row)).last;

/// The titles as they stand below each other.
List<String> _inOrder(WidgetTester tester) => [
  for (final row in find.byType(PictureRow).evaluate().toList()..sort((a, b) => _topOf(a).compareTo(_topOf(b))))
    (row.widget as PictureRow).title,
];

double _topOf(Element row) => (row.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
