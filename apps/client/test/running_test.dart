import 'package:client/i18n.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'language_files.dart';
import 'music_server.dart';

final _other = Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Ann', token: 't2');

/// Plays the first of three songs, with or [withoutPage].
Future<TestContext> _listen(WidgetTester tester, {bool withoutPage = false}) async {
  final ctx = TestContext(tester, MusicServer(songs: 3).all());
  await (withoutPage ? ctx.begin() : ctx.start());
  await ctx.playSongs(3);
  return ctx;
}

String? _playing(TestContext ctx) => ctx.session.player.state.value.item?.id;

void main() {
  setUpAll(useTestLanguages);

  group('without a page', () {
    testWidgets('someone who is signed in has their session, and their line to the server', (tester) async {
      final ctx = TestContext(tester, {
        'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed'},
      });

      await ctx.begin();
      await ctx.settle();

      expect(ctx.session.profile.user.value?.name, 'Zed');
      expect(ctx.socket.isOpen, isTrue);
      expect(ctx.server.to('/Sessions/Capabilities/Full'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('nobody has a session before they have signed in', (tester) async {
      final ctx = TestContext(tester, const {});

      await ctx.begin(isSignedIn: false);
      await ctx.settle();

      expect(ctx.running!.session.value, isNull);
      expect(ctx.socket.isOpen, isFalse);
      await ctx.finish();
    });

    testWidgets('music goes from song to song, and the server hears of it', (tester) async {
      final ctx = await _listen(tester, withoutPage: true);

      ctx.platform.player.sessions.last.sink.add(const PlayerEnded());
      await ctx.settle();

      expect(_playing(ctx), 's2');
      expect(ctx.server.to('/Sessions/Playing').map((request) => (request.body! as Map)['ItemId']), ['s1', 's2']);
      expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('another device has something played, paused, passed over and stopped', (tester) async {
      final ctx = TestContext(tester, {
        'GET /Items': newPage([newSong(1), newSong(2)]),
        for (var i = 1; i <= 2; i++) 'GET /Items/s$i': newSong(i),
        for (var i = 1; i <= 2; i++) 'POST /Items/s$i/PlaybackInfo': {'MediaSources': newSong(i)['MediaSources']},
      });
      await ctx.begin();
      await ctx.settle();
      Future<void> control(String command) async {
        ctx.socket.emit(SessionMessageType.playstate, {'Command': command});
        await ctx.settle();
      }

      ctx.socket.emit(SessionMessageType.play, {
        'PlayCommand': 'PlayNow',
        'ItemIds': ['s1', 's2'],
      });
      await ctx.settle();
      expect(_playing(ctx), 's1');
      expect(ctx.session.player.isMoving, isTrue);

      await control('Pause');
      expect(ctx.session.player.isMoving, isFalse);
      await control('NextTrack');
      expect(_playing(ctx), 's2');
      await control('Stop');
      expect(ctx.session.player.isIdle, isTrue);
      await ctx.finish();
    });

    testWidgets('things are found by their name', (tester) async {
      final ctx = TestContext(tester, MusicServer(songs: 3).all());
      await ctx.begin();

      final shelves = await ctx.session.newSearch().find('song');

      expect(shelves, isNotEmpty);
      await ctx.finish();
    });

    testWidgets('what someone else played ends when they are the one here no more', (tester) async {
      final ctx = await _listen(tester, withoutPage: true);
      final before = ctx.session;
      await ctx.services.accounts.signIn(_other, address: Uri.parse('http://server'));
      await ctx.settle();

      expect(before.player.isIdle, isTrue);
      expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
      expect(ctx.session.account.userName, 'Ann');
      expect(ctx.socket.isOpen, isTrue);

      await ctx.services.accounts.activate(null);
      await ctx.settle();
      expect(ctx.running!.session.value, isNull);
      expect(ctx.socket.isOpen, isFalse);
      await ctx.finish();
    });

    testWidgets('texts come in the language of whoever is there', (tester) async {
      final ctx = await _listen(tester, withoutPage: true);

      await tester.runAsync(() {
        ctx.session.preferences.reading.language.value = 'da';
        return Future<void>.delayed(const Duration(milliseconds: 100));
      });

      expect(t('home'), 'Hjem');
      expect(ctx.session.player.isMoving, isTrue);
      await ctx.finish();
    });
  });

  group('a page that comes later', () {
    testWidgets('opens on the song that plays', (tester) async {
      final ctx = await _listen(tester, withoutPage: true);
      final session = ctx.session;

      await ctx.openApp();

      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(ctx.session, session);
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.back();
      expect(find.byType(NowPlayingScreen), findsNothing);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(ctx.session.player.isMoving, isTrue);
      await ctx.finish();
    });

    testWidgets('opens on the film that plays', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.begin();
      await ctx.play(newFilm(1));

      await ctx.openApp();

      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('opens at home when nothing does', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.begin();

      await ctx.openApp();

      expect(find.text('Film 1'), findsWidgets);
      expect(find.byType(NowPlayingScreen), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('a page that goes and comes back finds the same music at its place', (tester) async {
    final ctx = await _listen(tester);
    final session = ctx.session;
    final player = ctx.platform.player.sessions.single;

    await tester.pumpWidget(const SizedBox());
    player.position = const Duration(minutes: 1);
    await ctx.settle();
    expect(player.log, isNot(contains('close')));
    expect(ctx.socket.isOpen, isTrue);
    expect(ctx.session.player.playback.position.value, const Duration(minutes: 1));

    await ctx.openApp();
    expect(ctx.session, session);
    expect(ctx.platform.player.sessions, [player]);
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    await ctx.press([playKey]);
    expect(ctx.session.player.isMoving, isFalse);
    await ctx.finish();
  });

  testWidgets('another language starts the pages over, and the music goes on', (tester) async {
    final ctx = await _listen(tester);
    final session = ctx.session;

    await tester.runAsync(() {
      session.preferences.reading.language.value = 'da';
      return Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await ctx.settle();

    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(find.text('Hjem'), findsOneWidget);
    expect(ctx.session, session);
    expect(ctx.platform.player.sessions, hasLength(1));
    expect(session.player.isMoving, isTrue);
    await ctx.finish();
  });

  testWidgets('a page after one that is gone does what others ask for', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await tester.pumpWidget(const SizedBox());
    ctx.socket.emit(SessionMessageType.generalCommand, {'Name': 'GoToSettings'});
    await ctx.settle();

    await ctx.openApp();
    ctx.socket.emit(SessionMessageType.generalCommand, {
      'Name': 'DisplayMessage',
      'Arguments': {'Text': 'Dinner is ready'},
    });
    await ctx.settle();

    expect(find.text('Dinner is ready'), findsOneWidget);
    await ctx.finish();
  });
}
