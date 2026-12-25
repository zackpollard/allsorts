import 'dart:async';

import 'package:client/components/hand_button.dart';
import 'package:client/components/row_list.dart';
import 'package:client/components/row_pull.dart';
import 'package:client/screens/details/playlist_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/title_sheet.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'music_server.dart';
import 'test_mouse.dart';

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
      Size size = const Size(390, 844),
      double textScale = 1,
      Completer<void>? isDone,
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
          for (final film in [...order])
            for (var to = 0; to < films; to++)
              'POST /Playlists/list/Items/m$film/Move/$to': (ApiRequest _) async {
                await isDone?.future;
                order
                  ..remove(film)
                  ..insert(to, film);
              },
        },
        ...answers,
      });
      await ctx.start(phone: size, edges: const EdgeInsets.only(top: 47, bottom: 34), textScale: textScale);
      ctx.services.hands!.useFinger();
      openItem(tester.element(find.byType(HomeShell)), const BaseItemDto(_playlist));
      await ctx.settle();
      final from = Offset(size.width - 200, size.height - 144);
      await ctx.fingers.pull(from, from - const Offset(0, 300));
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
      final title = tester.getCenter(find.text('Film 2'));

      await ctx.fingers.pull(
        from,
        to,
        meanwhile: () async {
          final lifted = tester.widgetList<PictureRow>(find.byType(PictureRow)).singleWhere((row) => row.isLifted);
          expect(lifted.title, 'Film 2');
          expect(tester.getCenter(find.text('Film 2')).dy - title.dy, moreOrLessEquals(to.dy - from.dy));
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

    for (final (form, size) in [('a phone', const Size(390, 844)), ('a tablet on its side', const Size(1180, 820))]) {
      testWidgets('a grip at the edge of the list that is only touched moves nothing on $form', (tester) async {
        final ctx = await onPhone(tester, films: 40, size: size);
        final edge = tester.getRect(find.byType(RowList));
        final middle = size.center(Offset.zero);
        for (final isLast in [true, false]) {
          Offset grip() {
            final grips = find.byType(RowGrip).hitTestable();
            return tester.getCenter(isLast ? grips.last : grips.first);
          }

          while (isLast ? grip().dy < edge.bottom - 90 : grip().dy > edge.top + 60) {
            await ctx.fingers.pull(middle, middle - const Offset(0, 30));
            await ctx.settle();
          }
          final (place, title) = (grip(), _titles(tester)[3]);
          final before = tester.getTopLeft(find.text(title));

          for (final frames in [10, 60]) {
            final finger = await ctx.fingers.touch(place);
            for (var i = 0; i < frames; i++) {
              await tester.pump(const Duration(milliseconds: 16));
            }
            await finger.up();
            await ctx.settle();
          }

          expect(moves(ctx), isEmpty);
          expect(tester.getTopLeft(find.text(title)), before);
        }
        await ctx.finish();
      });
    }

    for (final (form, size) in [('a phone', const Size(390, 844)), ('a tablet on its side', const Size(1180, 820))]) {
      testWidgets('the list stays where it is while someone lifts a line of it on $form', (tester) async {
        final ctx = await onPhone(tester, films: 40, size: size);
        // Whoever was on the lines before has the highlight there.
        await ctx.fingers.hold(tester.getCenter(find.text('Film 5')));
        await ctx.settle();
        await ctx.back();
        final offset = tester.getTopLeft(find.text('Film 4')).dy;
        final (from, to) = (gripOf(tester, 'Film 6'), gripOf(tester, 'Film 5'));

        final still = await ctx.fingers.touch(from);
        await ctx.settle();
        await still.moveBy(const Offset(0, 2));
        await still.up();
        await ctx.settle();
        expect(moves(ctx), isEmpty);
        expect(tester.getTopLeft(find.text('Film 4')).dy, offset);

        final finger = await ctx.fingers.touch(from);
        await ctx.settle();
        await finger.moveTo(to);
        await ctx.settle();
        expect(tester.getTopLeft(find.text('Film 4')).dy, offset);
        await finger.up();
        await ctx.settle();
        expect(moves(ctx), ['/Playlists/list/Items/m6/Move/4']);
        await ctx.finish();
      });
    }

    testWidgets('a grip only moves its line, also while the server is busy with the one before', (tester) async {
      final isDone = Completer<void>();
      final ctx = await onPhone(tester, isDone: isDone);
      await ctx.fingers.pull(gripOf(tester, 'Film 2'), gripOf(tester, 'Film 3'));
      await ctx.settle();
      final offset = tester.getTopLeft(find.text('Film 1')).dy;
      final (from, to) = (gripOf(tester, 'Film 1'), gripOf(tester, 'Film 3'));

      await ctx.fingers.tap(from);
      final finger = await ctx.fingers.touch(from);
      await finger.moveTo(to);
      await ctx.settle();
      expect(tester.getTopLeft(find.text('Film 1')).dy, offset, reason: 'neither the line nor the list moves');
      isDone.complete();
      await ctx.settle();
      await finger.moveBy(const Offset(0, 2));
      await finger.up();
      await ctx.settle();

      expect(find.byType(PlayerScreen), findsNothing);
      expect(moves(ctx), ['/Playlists/list/Items/m2/Move/2', '/Playlists/list/Items/m1/Move/1']);
      expect(_inOrder(tester), ['Film 3', 'Film 1', 'Film 2', 'Film 4', 'Film 5']);
      await ctx.finish();
    });

    testWidgets('a second finger on a grip changes nothing', (tester) async {
      final ctx = await onPhone(tester);
      final other = gripOf(tester, 'Film 5');

      await ctx.fingers.pull(
        gripOf(tester, 'Film 2'),
        gripOf(tester, 'Film 3'),
        meanwhile: () async {
          final second = await ctx.fingers.touch(other);
          await second.moveBy(const Offset(0, -300));
          await tester.pump();
          await second.up();
          await tester.pump();
        },
      );
      await ctx.settle();

      expect(moves(ctx), ['/Playlists/list/Items/m2/Move/2']);
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('a line goes back when the system takes the finger away', (tester) async {
      final ctx = await onPhone(tester);

      final finger = await ctx.fingers.touch(gripOf(tester, 'Film 2'));
      await finger.moveTo(gripOf(tester, 'Film 4'));
      await tester.pump();
      expect(_inOrder(tester).indexOf('Film 2'), 3);
      await finger.cancel();
      await ctx.settle();

      expect(moves(ctx), isEmpty);
      expect(_inOrder(tester).take(4), ['Film 1', 'Film 2', 'Film 3', 'Film 4']);
      expect(_rows(tester).where((row) => row.isLifted), isEmpty);
      await ctx.finish();
    });

    testWidgets('a line goes back when the list takes another form under the finger', (tester) async {
      final ctx = await onPhone(tester, size: const Size(1180, 820));

      final finger = await ctx.fingers.touch(gripOf(tester, 'Film 2'));
      await finger.moveTo(gripOf(tester, 'Film 4'));
      await tester.pump();
      tester.view.physicalSize = const Size(820, 1180);
      await ctx.settle();
      await finger.up();
      await ctx.settle();

      expect(moves(ctx), isEmpty);
      expect(_inOrder(tester), ['Film 1', 'Film 2', 'Film 3', 'Film 4', 'Film 5']);
      expect(_rows(tester).where((row) => row.isLifted), isEmpty);
      await ctx.finish();
    });

    testWidgets('someone can leave with a line in their hand', (tester) async {
      final ctx = await onPhone(tester);

      final finger = await ctx.fingers.touch(gripOf(tester, 'Film 2'));
      await finger.moveTo(gripOf(tester, 'Film 4'));
      await tester.pump();
      Navigator.pop(tester.element(find.byType(PlaylistScreen)));
      await ctx.settle();
      await finger.up();
      await ctx.settle();

      expect(find.byType(PlaylistScreen), findsNothing);
      expect(moves(ctx), isEmpty);
      await ctx.finish();
    });

    testWidgets('the other button of a mouse opens the menu of a line, on its grip as well', (tester) async {
      final ctx = await onPhone(tester);
      final mouse = TestMouse(ctx);

      await mouse.moveTo(gripOf(tester, 'Film 2'));
      await mouse.press(button: kSecondaryButton);
      expect(find.text('Remove from this playlist'), findsOneWidget);
      await ctx.back();

      expect(_rows(tester).where((row) => row.isLifted), isEmpty);
      final hand = await mouse.hold(gripOf(tester, 'Film 2'));
      await hand.moveTo(gripOf(tester, 'Film 3'));
      await hand.release();
      await ctx.settle();
      expect(moves(ctx), ['/Playlists/list/Items/m2/Move/2']);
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

    Future<void> chooseIn(TestContext ctx, String entry) async {
      await ctx.tester.ensureVisible(find.text(entry));
      await ctx.settle();
      await ctx.fingers.tap(ctx.tester.getCenter(find.text(entry)));
      await ctx.settle();
    }

    Finder moreOf(String title) => find.descendant(of: _lineOf(title), matching: find.byType(HandButton));

    for (final (form, size, textScale) in [
      ('a phone', const Size(390, 844), 1.0),
      ('a small phone', const Size(360, 640), 1.0),
      ('a phone with the largest texts', const Size(390, 844), 2.0),
      ('a tablet on its side', const Size(1180, 820), 1.0),
    ]) {
      testWidgets('each line has a button for its menu on $form', (tester) async {
        final ctx = await onPhone(
          tester,
          films: 12,
          size: size,
          textScale: textScale,
          answers: {'DELETE /Playlists/list/Items': 204},
        );
        expectTargets(tester);

        await ctx.fingers.tap(tester.getCenter(moreOf('Film 4')));
        await ctx.settle();
        expect(find.byType(PlayerScreen), findsNothing);
        await chooseIn(ctx, 'Remove from this playlist');

        expect(ctx.server.changes, ['DELETE /Playlists/list/Items?entryIds=m4']);
        await ctx.finish();
      });
    }

    testWidgets('a screen reader moves a line with the button for its menu', (tester) async {
      final semantics = tester.ensureSemantics();
      final ctx = await onPhone(tester);

      tester.semantics.tap(find.semantics.byLabel('More').at(3));
      await ctx.settle();
      await chooseIn(ctx, 'Move');

      expect(_rows(tester).singleWhere((row) => row.isLifted).title, 'Film 3');
      semantics.dispose();
      await ctx.finish();
    });

    for (final (kind, type) in [('films', 'Movie'), ('songs', 'Audio')]) {
      for (final textScale in [1.0, 1.3, 1.6, 2.0]) {
        testWidgets('long names of $kind have room beside the buttons with texts at $textScale', (tester) async {
          const name = 'The long way round the mountain, and all the way back again';
          final ctx = await onPhone(
            tester,
            size: const Size(360, 640),
            textScale: textScale,
            answers: {
              'GET /Items/list': {..._playlist, 'MediaType': type == 'Audio' ? 'Audio' : 'Video'},
              'GET /Playlists/list/Items': newPage([
                for (var film = 1; film <= 5; film++)
                  {
                    ...newFilm(film),
                    'Type': type,
                    'Name': '$name $film',
                    'Artists': ['The Somewhat Longer Orchestra of the Northern Mountains'],
                    'Album': 'Everything that was ever played there',
                  },
              ]),
            },
          );

          expect(find.text('$name 1'), findsOneWidget);
          await ctx.shoot('long-$kind-$textScale');
          await ctx.finish();
        });
      }
    }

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
Finder _lineOf(String title) => find.ancestor(of: find.text(title), matching: find.byType(Row)).at(1);

/// The titles as they stand below each other.
List<String> _inOrder(WidgetTester tester) => [
  for (final row in find.byType(PictureRow).evaluate().toList()..sort((a, b) => _topOf(a).compareTo(_topOf(b))))
    (row.widget as PictureRow).title,
];

double _topOf(Element row) => (row.renderObject! as RenderBox).localToGlobal(Offset.zero).dy;
