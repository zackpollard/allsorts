import 'package:client/components/button_row.dart';
import 'package:client/components/hand_button.dart';
import 'package:client/components/letter_rail.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/reading_page.dart';
import 'package:client/components/sheet.dart';
import 'package:client/components/way_back.dart';
import 'package:client/screens/music/artist_screen.dart';
import 'package:client/screens/music/cover.dart';
import 'package:client/screens/music/music_list_view.dart';
import 'package:client/screens/music/song_list.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);
const _tablet = Size(1180, 820);
const _artist = {'Id': 'ar1', 'Name': 'Ada', 'Type': 'MusicArtist'};

/// Opens the page of an album or an artist under a finger.
Future<TestContext> _open(
  WidgetTester tester,
  Map<String, Object?> item, {
  int songs = 3,
  Size? phone = _phone,
  EdgeInsets edges = _edges,
  double textScale = 1,
  Map<String, Object?> answers = const {},
}) async {
  final ctx = TestContext(tester, MusicServer(songs: songs, answers: answers).all());
  await ctx.start(phone: phone, edges: edges, textScale: textScale);
  openItem(tester.element(find.byType(Navigator).first), BaseItemDto(item));
  await ctx.settle();
  return ctx;
}

Future<void> _tap(TestContext ctx, Finder what) async {
  await ctx.fingers.tap(ctx.tester.getCenter(what));
  await ctx.settle();
}

/// Pulls the page up by the middle of [what].
Future<void> _pullUp(TestContext ctx, Finder what, {double by = 300}) async {
  final from = ctx.tester.getCenter(what);
  await ctx.fingers.pull(from, from - Offset(0, by));
  await ctx.settle();
}

Finder _moreOf(String song) => find.descendant(
  of: find.ancestor(of: find.text(song), matching: find.byWidgetPredicate((widget) => widget is Row)).last,
  matching: find.byType(HandButton),
);

void main() {
  group('an album', () {
    for (final (name, size, edges, textScale) in [
      ('a phone', _phone, _edges, 1.0),
      ('a small phone', const Size(360, 640), const EdgeInsets.symmetric(vertical: 24), 1.0),
      ('a small phone with large texts', const Size(360, 640), const EdgeInsets.symmetric(vertical: 24), 2.0),
      ('a phone on its side', const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21), 1.0),
      ('a tablet', const Size(820, 1180), EdgeInsets.zero, 1.0),
      ('a tablet on its side', _tablet, EdgeInsets.zero, 1.0),
    ]) {
      testWidgets('on $name has everything in sight and room for a finger', (tester) async {
        final ctx = await _open(tester, newAlbum(1), phone: size, edges: edges, textScale: textScale);

        expect(find.text(t('play')).hitTestable(), findsOneWidget);
        expectTargets(tester);
        await ctx.finish();
      });
    }

    testWidgets('has its songs below what it says about itself, and all of it goes up as one', (tester) async {
      final ctx = await _open(tester, newAlbum(1), songs: 20);
      final cover = tester.getRect(find.byType(Cover).first);
      expect(tester.getRect(find.text('Harbour')).left, greaterThan(cover.right));
      final song = tester.getRect(find.text('Song 1'));
      expect(song.top, greaterThan(cover.bottom));

      await _pullUp(ctx, find.text('Song 4'), by: 200);

      expect(tester.getRect(find.text('Song 1')).top, lessThan(song.top - 100));
      expect(tester.getRect(find.byType(Cover).first).top, lessThan(cover.top - 100));
      await ctx.finish();
    });

    testWidgets('on a wide tablet keeps its cover beside the songs, and a finger on those reaches what is below', (
      tester,
    ) async {
      final ctx = await _open(tester, newAlbum(1), songs: 20, phone: _tablet, edges: EdgeInsets.zero);
      final cover = tester.getRect(find.byType(Cover).first);
      expect(tester.getRect(find.text('Song 1')).left, greaterThan(cover.right));

      for (var i = 0; i < 4; i++) {
        await ctx.fingers.pull(const Offset(800, 600), const Offset(800, 150));
        await ctx.settle();
      }

      expect(find.text(t('more_from', {'artist': 'Ada'})).hitTestable(), findsOneWidget);
      expect(tester.getRect(find.byType(Cover).first), cover);
      await ctx.finish();
    });

    testWidgets('plays on from the song under the finger, and marks the one that plays', (tester) async {
      final ctx = await _open(tester, newAlbum(1));

      await _tap(ctx, find.text('Song 2'));

      expect(ctx.session.music.song.value?.id, 's2');
      await ctx.back();
      expect(ctx.session.player.queue.state.value.entries, hasLength(3));
      expect(songRows(tester).where((row) => row.isPlaying).map((row) => row.song?.name), ['Song 2']);
      await ctx.session.player.next();
      await ctx.settle();
      expect(songRows(tester).where((row) => row.isPlaying).map((row) => row.song?.name), ['Song 3']);
      await ctx.finish();
    });

    testWidgets('has the menu of a song behind its dots, and for a finger that stays', (tester) async {
      final ctx = await _open(tester, newAlbum(1));
      await _tap(ctx, _moreOf('Song 2'));
      expect(find.byType(SheetPage), findsOneWidget);
      expect(find.descendant(of: find.byType(SheetPage), matching: find.text('Song 2')), findsOneWidget);
      await ctx.back();
      expect(find.byType(SheetPage), findsNothing);

      await ctx.fingers.hold(tester.getCenter(find.text('Song 3')));
      await ctx.settle();

      expect(find.descendant(of: find.byType(SheetPage), matching: find.text('Song 3')), findsOneWidget);
      expect(ctx.session.music.song.value, isNull);
      await ctx.finish();
    });

    testWidgets('leads to its artist', (tester) async {
      final ctx = await _open(tester, newAlbum(1));

      await _tap(ctx, find.text('Ada').first);

      expect(find.byType(ArtistScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('names its discs above their songs', (tester) async {
      Map<String, Object?> onDisc(int disc, int number) => newSong(number, extra: {'ParentIndexNumber': disc});
      final ctx = await _open(
        tester,
        newAlbum(1),
        answers: {
          'GET /Items': newPage([onDisc(1, 1), onDisc(1, 2), onDisc(2, 3)]),
        },
      );

      double topOf(String text) => tester.getRect(find.text(text).first).top;
      expect([
        topOf('Disc 1'),
        topOf('Song 1'),
        topOf('Song 2'),
        topOf('Disc 2'),
        topOf('Song 3'),
      ], orderedEquals([topOf('Disc 1'), topOf('Song 1'), topOf('Song 2'), topOf('Disc 2'), topOf('Song 3')]..sort()));
      await ctx.finish();
    });

    testWidgets('of hundreds of songs builds only those near the screen', (tester) async {
      final ctx = await _open(tester, newAlbum(1), songs: 300);

      expect(songRows(tester).length, lessThan(30));
      for (var i = 0; i < 5; i++) {
        await ctx.fingers.throwAcross(const Offset(200, 700), const Offset(200, 200));
        await ctx.settle(const Duration(seconds: 2));
      }

      expect(songRows(tester).length, lessThan(40));
      expect(find.text('Song 1'), findsNothing);
      await ctx.finish();
    });

    testWidgets('without songs says so, with nothing to play', (tester) async {
      final ctx = await _open(tester, newAlbum(1), answers: {'GET /Items': newPage(const [])});

      expect(find.text(t('library_empty')), findsOneWidget);
      expect(find.text(t('play')), findsNothing);
      await ctx.finish();
    });

    testWidgets('goes from its buttons to the songs and back with keys, below each other and beside', (tester) async {
      for (final (size, there, back) in [
        (_phone, [down, down], [up]),
        (_tablet, [right, right, right, right, right], [left]),
      ]) {
        final ctx = await _open(tester, newAlbum(1), phone: size, edges: EdgeInsets.zero);
        ctx.services.hands!.useKeys();
        await ctx.settle();

        await ctx.press(there);
        expect(focusedSong(tester), 'Song 1');
        await ctx.press([down]);
        expect(focusedSong(tester), 'Song 2');
        if (size == _phone) {
          await ctx.press([up]);
        }
        await ctx.press(back);

        expect(focusedSong(tester), isNull);
        await ctx.finish();
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('plays from the song that the keys are on with the play key, which then belongs to the music', (
      tester,
    ) async {
      final ctx = await _open(tester, newAlbum(1), edges: EdgeInsets.zero);
      ctx.services.hands!.useKeys();
      await ctx.settle();
      await ctx.press([down, down, down]);
      expect(focusedSong(tester), 'Song 2');

      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
      expect(ctx.session.music.song.value?.id, 's2');
      expect(ctx.playing.log, isNot(contains('pause')));
      expect(ctx.session.music.isOn, isTrue);
      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

      expect(ctx.session.music.isOn, isFalse);
      expect(ctx.session.music.song.value?.id, 's2');
      await ctx.finish();
    });

    for (final (name, upright) in const [('phone', _phone), ('tablet', Size(820, 1180))]) {
      testWidgets('stays at the songs in sight when a $name is turned', (tester) async {
        final ctx = await _open(tester, newAlbum(1), songs: 60, phone: upright, edges: EdgeInsets.zero);
        final middle = upright.width / 2;
        for (var i = 0; i < 3; i++) {
          await ctx.fingers.pull(Offset(middle, 700), Offset(middle, 200));
        }
        await ctx.settle();
        final first = tester.widgetList<SongRow>(find.byType(SongRow).hitTestable()).elementAt(1).song!.name!;
        expect(first, isNot('Song 1'));

        tester.view.physicalSize = upright.flipped;
        await ctx.settle();

        expect(find.text(first).hitTestable(), findsOneWidget);
        await ctx.finish();
      });
    }
  });

  group('a music library', () {
    const library = {'Id': 'music', 'Name': 'Music', 'Type': 'CollectionFolder', 'CollectionType': 'music'};

    /// Opens one of its tabs, which may be further along their row.
    Future<TestContext> openTab(
      WidgetTester tester,
      String tab, {
      Size phone = _phone,
      EdgeInsets edges = _edges,
      double textScale = 1,
      int songs = 60,
      int albums = 60,
    }) async {
      final ctx = TestContext(tester, MusicServer(songs: songs, albums: albums).all());
      await ctx.start(phone: phone, edges: edges, textScale: textScale);
      openItem(tester.element(find.byType(Navigator).first), BaseItemDto(library));
      await ctx.settle();
      final name = find.text(t(tab));
      await tester.ensureVisible(name);
      await ctx.settle();
      await _tap(ctx, name);
      return ctx;
    }

    for (final (name, size, edges, textScale) in [
      ('a phone', _phone, _edges, 1.0),
      ('a small phone with large texts', const Size(360, 640), const EdgeInsets.symmetric(vertical: 24), 2.0),
      ('a phone on its side', const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21), 1.0),
      ('a tablet', const Size(820, 1180), EdgeInsets.zero, 1.0),
    ]) {
      for (final tab in ['albums', 'songs', 'genres', 'suggestions']) {
        testWidgets('has room for a finger on $name, with its $tab', (tester) async {
          final ctx = await openTab(tester, tab, phone: size, edges: edges, textScale: textScale);

          // One letter follows on the other, and a finger slides over them.
          expectTargets(
            tester,
            except: find.descendant(of: find.byType(LetterRail), matching: find.byType(Pressable)),
          );
          await ctx.finish();
        });
      }
    }

    testWidgets('has its tools go up with the songs, and how many there are beside its name', (tester) async {
      final ctx = await openTab(tester, 'songs');
      final sort = find.byIcon(AppIcons.ascending);
      final before = tester.getRect(sort);
      expect(before.bottom, lessThan(tester.getRect(find.text('Song 1')).top));
      expect(find.text('60'), findsOneWidget);

      await _pullUp(ctx, find.text('Song 5'), by: 150);

      expect(sort.hitTestable(), findsNothing);
      expect(find.text('Song 5').hitTestable(), findsOneWidget);
      await _tap(ctx, find.text('Song 5'));
      expect(ctx.session.music.song.value?.id, 's5');
      await ctx.finish();
    });

    testWidgets('has letters beside a long list, which say where that is', (tester) async {
      final ctx = await openTab(tester, 'albums');

      final rail = tester.widget<LetterRail>(find.byType(LetterRail));
      expect(rail.isInOrder, isTrue);
      expect(rail.here?.value, isNotNull);
      expect(
        tester.getRect(find.byType(LetterRail)).top,
        greaterThan(tester.getRect(find.byIcon(AppIcons.filter)).top),
      );
      await ctx.finish();
    });

    testWidgets('leads from the first song to the tools with keys, and back', (tester) async {
      final ctx = await openTab(tester, 'songs');
      ctx.services.hands!.useKeys();
      await ctx.settle();
      await ctx.press([down, down]);
      final song = focusedSong(tester);
      expect(song, isNotNull);

      while (focusedSong(tester) != null) {
        await ctx.press([up]);
      }
      expect(
        tester.widgetList<ButtonRow>(find.byType(ButtonRow)).any((row) => row.focusNode?.hasFocus ?? false),
        isTrue,
      );
      expect(find.byIcon(AppIcons.ascending).hitTestable(), findsOneWidget);
      await ctx.press([down]);

      expect(focusedSong(tester), 'Song 1');
      await ctx.finish();
    });

    testWidgets('says that nothing fits the filters below its tools', (tester) async {
      final ctx = await openTab(tester, 'songs', songs: 0);

      expect(find.byIcon(AppIcons.filter).hitTestable(), findsOneWidget);
      expect(find.text(t('library_empty')), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says how many its filters leave', (tester) async {
      final ctx = await openTab(tester, 'songs');

      await _tap(ctx, find.byIcon(AppIcons.filter));

      expect(find.text(plural('filter_show_titles', 60)).hitTestable(), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('names the artist of a list of songs beside the way back, and not on each line', (tester) async {
      final ctx = await _open(tester, _artist, songs: 9);
      await _tap(ctx, find.text(t('all_songs')));

      final title = tester.getRect(find.text('Ada'));
      expect(title.center.dy, closeTo(tester.getRect(find.byType(BackArrow)).center.dy, 14));
      expect(find.text('9'), findsWidgets);
      await ctx.finish();
    });
  });

  testWidgets('a playlist that is started here is among the first in a car, however it was started', (tester) async {
    const playlist = {'Id': 'list', 'Name': 'Sunday', 'Type': 'Playlist', 'MediaType': 'Audio'};
    for (final (size, start, isUnnoted, noted) in [
      (_phone, t('play'), false, ['Sunday']),
      (_phone, t('shuffle'), false, ['Sunday']),
      (_phone, t('play'), true, <String>[]),
      (null, t('play'), false, <String>[]),
    ]) {
      final ctx = await _open(
        tester,
        playlist,
        phone: size,
        answers: {
          'GET /Playlists/list/Items': newPage([newSong(1), newSong(2)]),
          'GET /Items/list': playlist,
        },
      );

      ctx.session.player.isUnnoted.value = isUnnoted;
      await _tap(ctx, find.text(start).first);

      expect(ctx.session.music.song.value, isNotNull);
      expect(ctx.session.memory.playlists.map((playlist) => playlist.name), noted);
      await ctx.finish();
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('an artist', () {
    final overview = 'Sings at the harbour. ' * 30;

    for (final (name, size, edges, textScale) in [
      ('a phone', _phone, _edges, 1.0),
      ('a small phone with large texts', const Size(360, 640), const EdgeInsets.symmetric(vertical: 24), 2.0),
      ('a phone on its side', const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21), 1.0),
      ('a tablet on its side', _tablet, EdgeInsets.zero, 1.0),
    ]) {
      testWidgets('on $name has a whole name, and room for a finger', (tester) async {
        final ctx = await _open(
          tester,
          _artist,
          phone: size,
          edges: edges,
          textScale: textScale,
          answers: {
            'GET /Items/ar1': {..._artist, 'Name': 'Low Tide Orchestra', 'Overview': overview},
          },
        );

        final name = tester.renderObject<RenderBox>(find.text('Low Tide Orchestra').first);
        expect(name.size.width, greaterThan(100));
        expectTargets(tester);
        await ctx.finish();
      });
    }

    testWidgets('plays a song from its list, and has the way to all of them below', (tester) async {
      final ctx = await _open(tester, _artist, songs: 9);
      expect(shownSongs(tester), hasLength(5));

      await _tap(ctx, find.text('Song 2'));
      expect(ctx.session.music.song.value?.id, 's2');
      await ctx.back();
      await _pullUp(ctx, find.text('Song 3'), by: 200);
      await _tap(ctx, find.text(t('all_songs')));

      expect(find.byType(MusicListScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('with no more songs than those has no way to more', (tester) async {
      final ctx = await _open(tester, _artist);

      expect(shownSongs(tester), hasLength(3));
      expect(find.text(t('all_songs')), findsNothing);
      await ctx.finish();
    });

    testWidgets('has the way to all songs among its buttons where those have room', (tester) async {
      final ctx = await _open(tester, _artist, songs: 9, phone: const Size(820, 1180), edges: EdgeInsets.zero);

      expect(find.text(t('all_songs')), findsOneWidget);
      await _tap(ctx, find.text(t('all_songs')));

      expect(find.byType(MusicListScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('tells all of its story to whoever taps the first lines', (tester) async {
      final ctx = await _open(
        tester,
        _artist,
        answers: {
          'GET /Items/ar1': {..._artist, 'Overview': overview},
        },
      );

      await _tap(ctx, find.text(overview));

      expect(find.byType(ReadingPage), findsOneWidget);
      await ctx.finish();
    });
  });
}
