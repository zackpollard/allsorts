import 'dart:async';

import 'package:client/app.dart';
import 'package:client/components/edges.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/playing_strip.dart';
import 'package:client/components/spinner.dart';
import 'package:client/components/way_back.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/libraries_view.dart';
import 'package:client/screens/music/music_sign.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:client/screens/remote/control_screen.dart';
import 'package:client/screens/search_view.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _tablet = Size(820, 1180);

void main() {
  final strip = find.byType(PlayingStrip);
  final sign = find.byType(MusicSign);

  /// Back on the first page after songs were put on there.
  Future<TestContext> listen(
    WidgetTester tester, {
    Size? phone,
    Size? window,
    EdgeInsets edges = EdgeInsets.zero,
    double textScale = 1,
    int songs = 3,
    Map<String, Object?> answers = const {},
  }) async {
    final ctx = TestContext(tester, MusicServer(answers: answers).all());
    await ctx.start(phone: phone, window: window, edges: edges, textScale: textScale);
    await ctx.playSongs(songs);
    await ctx.back();
    expect(find.byType(NowPlayingScreen), findsNothing);
    return ctx;
  }

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  Finder button(String key) => find.descendant(of: strip, matching: find.bySemanticsLabel(t(key)));

  group('music that plays is', () {
    for (final (name, phone, window, isStrip) in [
      ('at the lower edge of a phone', _phone, null, true),
      ('at the lower edge of a phone on its side', const Size(844, 390), null, true),
      ('at the lower edge of a tablet', _tablet, null, true),
      ('at the lower edge of a narrow window', null, const Size(480, 700), true),
      ('in the corner of a wide window', null, const Size(1280, 800), false),
      ('in the corner of a TV', null, null, false),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await listen(tester, phone: phone, window: window);

        expect((strip.evaluate().length, sign.evaluate().length), isStrip ? (1, 0) : (0, 1));
        expect(find.text('Song 1'), findsOneWidget);
        await ctx.session.player.stop();
        await ctx.settle();
        expect((strip.evaluate().length, sign.evaluate().length), (0, 0));
        await ctx.finish();
      });
    }

    testWidgets('where whatever is at hand gets at it', (tester) async {
      final ctx = await listen(tester, window: const Size(1000, 700));

      ctx.platform.atHand.value = (touch: true, pointer: true, keyboard: true);
      await ctx.settle();
      expect((strip.evaluate().length, sign.evaluate().length), (1, 0));
      ctx.platform.atHand.value = (touch: false, pointer: true, keyboard: true);
      await ctx.settle();

      expect((strip.evaluate().length, sign.evaluate().length), (0, 1));
      await ctx.finish();
    });
  });

  testWidgets('a TV that can be touched keeps the sign', (tester) async {
    final ctx = await listen(tester);

    ctx.platform.atHand.value = inHand;
    await ctx.settle();

    expect((strip.evaluate().length, sign.evaluate().length), (0, 1));
    await ctx.finish();
  });

  for (final (phone, textScale) in const [(_phone, 1.0), (Size(360, 640), 1.0), (_phone, 2.0)]) {
    testWidgets('leaves the places their room on $phone with texts of ${(100 * textScale).round()} %', (tester) async {
      final ctx = await listen(tester, phone: phone, textScale: textScale);

      final bar = find.byType(PlacesBar);
      expect(tester.getRect(strip).bottom, lessThanOrEqualTo(tester.getRect(bar).top));
      expect(tester.getRect(bar).width, phone.width);
      for (final (name, page) in [('Search', SearchView), ('Libraries', LibrariesView)]) {
        await tap(ctx, find.descendant(of: bar, matching: find.text(name)));
        expect(find.byType(page), findsOneWidget);
      }
      await ctx.finish();
    });
  }

  testWidgets('comes with every page, which ends above it', (tester) async {
    final ctx = await listen(tester, phone: _phone, edges: const EdgeInsets.only(top: 47, bottom: 34));
    late double lower;
    final page = Builder(
      builder: (context) {
        lower = WithinEdges.lowerOf(context);
        return const Placeholder();
      },
    );
    Navigator.of(tester.element(find.byType(HomeShell))).push(screenRoute<void>(page)).ignore();
    await ctx.settle();

    expect(find.byType(BackArrow).hitTestable(), findsOneWidget);
    expect(lower, _phone.height - tester.getRect(strip).top);
    await ctx.session.player.stop();
    await ctx.settle();
    expect(lower, 34);
    await ctx.finish();
  });

  group('the page for music opens', () {
    for (final (name, open) in <(String, Future<void> Function(TestContext, Offset))>[
      ('with a tap', (ctx, place) => ctx.fingers.tap(place)),
      ('when the strip is pulled up', (ctx, place) => ctx.fingers.pull(place, place - const Offset(0, 80))),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await listen(tester, phone: _phone);

        await open(ctx, tester.getCenter(find.text('Song 1')));
        await ctx.settle();

        expect(find.byType(NowPlayingScreen), findsOneWidget);
        await ctx.finish();
      });
    }
  });

  testWidgets('a thumb stops the music, and goes through the songs up to the last one', (tester) async {
    final ctx = await listen(tester, phone: _phone, songs: 2);
    expect(find.descendant(of: strip, matching: find.text('Ada')), findsOneWidget);
    expect(button('previous_song'), findsNothing);
    expectTargets(tester, except: find.byWidgetPredicate((widget) => widget is! PlayingStrip));

    await tap(ctx, button('pause'));
    expect(ctx.playing.log.last, 'pause');
    await tap(ctx, button('play'));
    expect(ctx.playing.log.last, 'play');
    await tap(ctx, button('next_song'));
    expect(find.text('Song 2'), findsOneWidget);
    await tap(ctx, button('next_song'));

    expect(ctx.session.music.song.value?.id, 's2');
    expect(find.byType(NowPlayingScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('a tablet has room for the way to the song before', (tester) async {
    final ctx = await listen(tester, phone: _tablet);
    await tap(ctx, button('next_song'));
    expect(find.text('Song 2'), findsOneWidget);

    await tap(ctx, button('previous_song'));

    expect(find.text('Song 1'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('shows how far the song is', (tester) async {
    final ctx = await listen(tester, phone: _phone);

    await ctx.playUntil(songLength ~/ 4);

    expect(tester.widget<StripProgress>(find.byType(StripProgress)).share, closeTo(0.25, 0.01));
    await ctx.finish();
  });

  group('a book', () {
    Map<String, Object?> newBook({List<String> chapters = const ['One', 'Two']}) => newSong(
      1,
      extra: {
        'Type': 'AudioBook',
        'AlbumArtist': 'Ada',
        'RunTimeTicks': const Duration(hours: 2).inTicks,
        'MediaSources': [
          {
            ...((newSong(1)['MediaSources']! as List).single as Map<String, Object?>),
            'RunTimeTicks': const Duration(hours: 2).inTicks,
          },
        ],
        'Chapters': [
          for (final (index, name) in chapters.indexed)
            {'Name': name, 'StartPositionTicks': Duration(minutes: 30 * index).inTicks},
        ],
      },
    );

    testWidgets('says which chapter that is, and how much is left', (tester) async {
      final ctx = await listen(tester, phone: _phone, songs: 1, answers: {'GET /Items/s1': newBook()});

      await ctx.playUntil(const Duration(minutes: 10));
      expect(find.text('One · 1h 50m left'), findsOneWidget);
      await ctx.playUntil(const Duration(minutes: 75));

      expect(find.text('Two · 45 min left'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('goes back and on by its chapters, and never to its start by mistake', (tester) async {
      final ctx = await listen(
        tester,
        phone: _tablet,
        songs: 1,
        answers: {
          'GET /Items/s1': newBook(chapters: const ['One', 'Two', 'Three']),
        },
      );
      Future<void> goFrom(Duration place, String key) async {
        await ctx.session.player.seekTo(place);
        await ctx.settle();
        await tap(ctx, button(key));
        await ctx.settle(const Duration(seconds: 1));
      }

      await goFrom(const Duration(minutes: 75), 'previous');
      expect(ctx.playing.log.last, 'seek 3600');
      await goFrom(const Duration(minutes: 40), 'previous');
      expect(ctx.playing.log.last, 'seek 1800');
      await goFrom(const Duration(minutes: 40), 'next');
      expect(ctx.playing.log.last, 'seek 3600');

      expect(tester.getSemantics(button('next')), isSemantics(isEnabled: false));
      await ctx.session.player.seekTo(const Duration(minutes: 5));
      await ctx.settle();
      expect(tester.getSemantics(button('next')), isSemantics(isEnabled: true));
      await ctx.finish();
    });

    testWidgets('shows at once where a tap leads', (tester) async {
      final ctx = await listen(tester, phone: _phone, songs: 1, answers: {'GET /Items/s1': newBook()});

      await ctx.fingers.tap(tester.getCenter(button('next')));
      await tester.pump();

      expect(tester.widget<StripProgress>(find.byType(StripProgress)).share, closeTo(0.25, 0.01));
      await ctx.settle(const Duration(seconds: 1));
      await ctx.finish();
    });

    testWidgets('of one part has no way back but its page', (tester) async {
      final ctx = await listen(
        tester,
        phone: _tablet,
        songs: 1,
        answers: {'GET /Items/s1': newBook(chapters: const [])},
      );

      expect(button('pause'), findsOneWidget);
      expect(button('previous'), findsNothing);
      await ctx.finish();
    });

    testWidgets('without chapters says who wrote it', (tester) async {
      final ctx = await listen(
        tester,
        phone: _phone,
        songs: 1,
        answers: {'GET /Items/s1': newBook(chapters: const [])},
      );

      await ctx.playUntil(const Duration(minutes: 90));

      expect(find.text('Ada · 30 min left'), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('gives way to the device that the music goes on at', (tester) async {
    final ctx = await listen(
      tester,
      phone: _phone,
      answers: {
        'GET /Sessions': [
          {'Id': 's2', 'DeviceId': 'other', 'DeviceName': 'Bedroom', 'UserId': 'u1', 'SupportsRemoteControl': true},
        ],
        'POST /Sessions/s2/Playing': 204,
      },
    );
    await tap(ctx, strip);

    await tap(ctx, find.bySemanticsLabel(t('play_on')));
    await tap(ctx, find.text('Bedroom'));
    expect(find.byType(ControlScreen), findsOneWidget);
    await ctx.back();

    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(ctx.session.music.song.value, isNull);
    expect(find.descendant(of: strip, matching: find.text('Bedroom')), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('goes when someone else takes over', (tester) async {
    final ctx = await listen(tester, phone: _phone);

    await ctx.services.accounts.signIn(
      Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Amy', token: 't2'),
      address: Uri.parse(ctx.serverAddress),
    );
    await ctx.settle();

    expect(ctx.services.accounts.active.value!.userName, 'Amy');
    expect(find.byType(HomeShell), findsOneWidget);
    expect(strip, findsNothing);
    await ctx.finish();
  });

  testWidgets('says that songs are on their way, and why one does not play', (tester) async {
    final ctx = TestContext(tester, MusicServer().all());
    await ctx.start(phone: _phone);
    final songs = ctx.server.answers['GET /Items'] = Completer<Object?>();
    unawaited(ctx.session.music.play(BaseItemDto(newAlbum(1))));
    await ctx.settle();
    expect(find.descendant(of: strip, matching: find.text(t('music_loading'))), findsOneWidget);
    expect(find.descendant(of: strip, matching: find.byType(Spinner)), findsOneWidget);
    await tap(ctx, strip);
    expect(find.byType(NowPlayingScreen), findsNothing);

    ctx.server.answers['POST /Items/s1/PlaybackInfo'] = 500;
    songs.complete(newPage([newSong(1)]));
    await ctx.settle();
    await ctx.back();

    expect(find.descendant(of: strip, matching: find.text(t('music_error_unplayable'))), findsOneWidget);
    ctx.server.answers['POST /Items/s1/PlaybackInfo'] = songAnswers['POST /Items/s1/PlaybackInfo'];
    await tap(ctx, button('play'));
    expect(button('pause'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('is named aloud with the one who sings', (tester) async {
    final semantics = tester.ensureSemantics();
    final ctx = await listen(tester, phone: _phone);

    expect(find.semantics.byLabel('Song 1, Ada'), findsOne);
    semantics.dispose();
    await ctx.finish();
  });
}
