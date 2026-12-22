import 'package:client/components/item_card.dart';
import 'package:client/components/letter_rail.dart';
import 'package:client/constants.dart';
import 'package:client/screens/details/playlist_screen.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/music/album_screen.dart';
import 'package:client/screens/music/artist_screen.dart';
import 'package:client/screens/music/music_list_view.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

Future<TestContext> _start(WidgetTester tester, [MusicServer? server]) async {
  final ctx = TestContext(tester, (server ?? MusicServer()).all());
  await ctx.start();
  return ctx;
}

/// Opens the page of an item, as selecting it anywhere does.
Future<TestContext> _openPage(WidgetTester tester, Map<String, Object?> item, [MusicServer? server]) async {
  final ctx = await _start(tester, server);
  openItem(tester.element(find.byType(ItemCard).first), BaseItemDto(item));
  await ctx.settle();
  return ctx;
}

String? _focusedCard(WidgetTester tester) => [
  for (final card in tester.widgetList<ItemCard>(find.byType(ItemCard)))
    if (card.isFocused) card.item.name,
].firstOrNull;

/// The last request for a list of this kind.
Map<String, String> _lastList(TestContext ctx, String kind) => {
  for (final MapEntry(:key, :value)
      in ctx.server
          .to('/Items')
          .map((request) => request.uri.queryParametersAll)
          .lastWhere((asked) => asked['includeItemTypes']!.single == kind)
          .entries)
    key: value.join(','),
};

void main() {
  group('library', () {
    testWidgets('has a tab for each way to look at it', (tester) async {
      final ctx = await _start(tester);
      await ctx.openLibrary();
      for (final tab in ['Suggestions', 'Albums', 'Album artists', 'Artists', 'Playlists', 'Songs', 'Genres']) {
        expect(find.text(tab), findsOneWidget);
      }
      expect(find.text('Recently added'), findsOneWidget);

      await ctx.press([up, right, down]);

      expect(_focusedCard(tester), 'Harbour');
      await ctx.finish();
    });

    testWidgets('holds the remote where there is nothing to suggest', (tester) async {
      final ctx = await _start(
        tester,
        MusicServer(
          answers: {
            'GET /Items/Latest': const <Object?>[],
            for (final path in ['/Items', '/Artists', '/Artists/AlbumArtists']) 'GET $path': newPage(const []),
          },
        ),
      );
      await ctx.openLibrary();
      Color? shade() => tester.widget<Text>(find.text('Nothing here yet')).style?.color;
      expect(shade(), Palette.text);

      await ctx.press([up]);

      expect(shade(), Palette.textMuted);
      await ctx.finish();
    });

    testWidgets('opens on the tab chosen in any app', (tester) async {
      final ctx = await _start(
        tester,
        MusicServer(
          answers: {
            'GET /DisplayPreferences/usersettings': {
              'CustomPrefs': {'landing-music': 'songs'},
            },
          },
        ),
      );
      await ctx.press([up, right, down]);

      expect(focusedSong(tester), 'Song 1');
      await ctx.finish();
    });

    for (final (name, tab, screen) in [
      ('an album', 1, AlbumScreen),
      ('an artist', 2, ArtistScreen),
      ('a playlist', 4, PlaylistScreen),
      ('a genre', 6, MusicListScreen),
    ]) {
      testWidgets('selecting $name opens it', (tester) async {
        final ctx = await _start(tester);
        await ctx.openLibrary(tab: tab);

        await ctx.press([select]);

        expect(find.byType(screen), findsOneWidget);
        await ctx.finish();
      });
    }

    testWidgets('shows what can be done when nothing fits the filters', (tester) async {
      final ctx = await _start(tester);
      await ctx.openLibrary(tab: 1);
      await ctx.chooseTool('Filter');
      expect(ctx.choices.first, 'Favourites');
      ctx.server.answers['GET /Items'] = newPage(const []);

      await ctx.press([select, select]);
      await ctx.back();
      await ctx.back();
      expect(_lastList(ctx, 'MusicAlbum')['filters'], 'IsFavorite');
      expect(find.text('Nothing matches'), findsOneWidget);
      ctx.server.answers['GET /Items'] = newPage([newAlbum(1)]);
      await ctx.press([down, select]);

      expect(_lastList(ctx, 'MusicAlbum')['filters'], isNull);
      expect(_focusedCard(tester), 'Harbour');
      await ctx.finish();
    });

    testWidgets('keeps the order of a list', (tester) async {
      final ctx = await _start(tester);
      await ctx.openLibrary(tab: 1);
      await ctx.chooseTool('Sort: Name');
      await ctx.choose('Album artist');
      expect(_lastList(ctx, 'MusicAlbum')['sortBy'], startsWith('AlbumArtist'));

      await ctx.press([up, up, left, down]);
      await ctx.openLibrary(tab: 1);

      expect(_lastList(ctx, 'MusicAlbum')['sortBy'], startsWith('AlbumArtist'));
      expect(find.text('Sort: Album artist'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('choosing the order in force turns it around', (tester) async {
      final ctx = await _start(tester);
      await ctx.openLibrary(tab: 1);

      await ctx.chooseTool('Sort: Name');
      await ctx.press([select]);

      expect(_lastList(ctx, 'MusicAlbum')['sortOrder'], 'Descending');
      await ctx.finish();
    });

    testWidgets('long lists of albums have letters beside them', (tester) async {
      final ctx = await _start(tester, MusicServer(albums: 60));
      await ctx.openLibrary(tab: 1);
      expect(find.byType(LetterRail), findsOneWidget);

      await ctx.press([right, right, right, right, right, right, right, right, down, down, select]);

      // The server is asked for the place of the letter, and the list stays whole.
      expect(_lastList(ctx, 'MusicAlbum')['nameLessThan'], 'B');
      expect(find.text('60 items'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says so when the server is away, and tries again', (tester) async {
      final ctx = await _start(tester);
      final answer = ctx.server.answers['GET /Items'];
      ctx.server.answers['GET /Items'] = const ServerUnreachable('gone');
      await ctx.openLibrary(tab: 5);
      expect(find.text('Try again'), findsOneWidget);
      await ctx.shoot('music-list-failed');

      ctx.server.answers['GET /Items'] = answer;
      await ctx.press([select]);

      expect(focusedSong(tester), 'Song 1');
      await ctx.finish();
    });
  });

  group('a list of songs', () {
    testWidgets('plays on from the song that is selected', (tester) async {
      final ctx = await _start(tester);
      await ctx.openLibrary(tab: 5);

      await ctx.press([down, select]);

      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(ctx.session.music.song.value?.id, 's2');
      expect(ctx.session.player.queue.state.value.entries.map((entry) => entry.item.id), ['s1', 's2', 's3']);
      await ctx.finish();
    });

    testWidgets('covers thousands of songs while the key is held, asking only for what is near', (tester) async {
      final ctx = await _start(tester, MusicServer(songs: 20000));
      await ctx.openLibrary(tab: 5);
      ctx.server.requests.clear();

      await tester.sendKeyDownEvent(down);
      for (var i = 0; i < 100; i++) {
        await tester.sendKeyRepeatEvent(down);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.sendKeyUpEvent(down);
      await ctx.settle();

      final reached = int.parse(focusedSong(tester)!.split(' ').last);
      expect(reached, greaterThan(500));
      expect(shownSongs(tester), hasLength(lessThan(30)));
      expect(shownSongs(tester), isNot(contains(null)));
      expect(ctx.server.to('/Items'), hasLength(lessThan(25)));
      await ctx.finish();
    });

    testWidgets('keeps the highlight on its song when others come before it, and goes to the last one left', (
      tester,
    ) async {
      final ctx = await _start(tester);
      Future<void> change(List<int> songs) async {
        ctx.server.answers['GET /Items'] = newPage([for (final number in songs) newSong(number)]);
        ctx.session.library.markChanged(const LibraryChange.anything());
        await ctx.settle();
      }

      await ctx.openLibrary(tab: 5);
      await ctx.press([down]);
      expect(focusedSong(tester), 'Song 2');

      await change([8, 9, 1, 2, 3]);
      expect(focusedSong(tester), 'Song 2');
      await change([8, 9]);

      expect(focusedSong(tester), 'Song 9');
      await ctx.finish();
    });

    testWidgets('leads to the buttons above with Left, from however far down', (tester) async {
      final ctx = await _start(tester, MusicServer(songs: 500));
      await ctx.openLibrary(tab: 5);
      await ctx.press([down, down, down, left]);
      expect(focusedSong(tester), isNull);

      await ctx.press([down]);

      expect(focusedSong(tester), 'Song 4');
      await ctx.finish();
    });

    testWidgets('marks the song that plays', (tester) async {
      final ctx = await _start(tester);
      await ctx.openLibrary(tab: 5);
      await ctx.press([down, select]);
      await ctx.back();

      final playing = [
        for (final row in songRows(tester))
          if (row.isPlaying) row.song?.name,
      ];
      expect(playing, ['Song 2']);
      await ctx.finish();
    });
  });

  group('album', () {
    testWidgets('lists its discs, and plays on from a song', (tester) async {
      Map<String, Object?> onDisc(int disc, int number) => newSong(number, extra: {'ParentIndexNumber': disc});
      final ctx = await _openPage(
        tester,
        newAlbum(1),
        MusicServer(
          answers: {
            'GET /Items': newPage([onDisc(1, 1), onDisc(1, 2), onDisc(2, 3)]),
          },
        ),
      );
      expect(find.text('Disc 1'), findsOneWidget);
      expect(find.text('Disc 2'), findsOneWidget);
      expect(find.textContaining('3 songs'), findsOneWidget);

      await ctx.press([right, right, right, right, right, down, select]);

      expect(ctx.session.music.song.value?.id, 's2');
      expect(ctx.session.player.queue.state.value.entries, hasLength(3));
      await ctx.finish();
    });

    testWidgets('leads from the buttons to the songs and back, and to what is below', (tester) async {
      final ctx = await _openPage(tester, newAlbum(1));
      await ctx.press([right, right, right, right, right]);
      expect(focusedSong(tester), 'Song 1');

      await ctx.press([left]);
      expect(focusedSong(tester), isNull);
      await ctx.press([right, down, down, down]);
      expect(find.text('More from Ada'), findsOneWidget);
      expect(_focusedCard(tester), 'Album 2');
      await ctx.press([up]);

      expect(focusedSong(tester), 'Song 3');
      await ctx.finish();
    });

    testWidgets('can be made a favourite', (tester) async {
      final ctx = await _openPage(tester, newAlbum(1));
      ctx.server.answers['POST /UserFavoriteItems/al1'] = const {'IsFavorite': true};

      await ctx.press([right, right, right, select]);

      expect(ctx.server.changes, ['POST /UserFavoriteItems/al1']);
      await ctx.finish();
    });

    testWidgets('has nothing to play for someone who may not', (tester) async {
      final ctx = await _openPage(
        tester,
        newAlbum(1),
        MusicServer(
          answers: {
            'GET /Users/Me': {
              'Id': 'u1',
              'Policy': {'EnableMediaPlayback': false},
            },
          },
        ),
      );

      expect(find.text('Play'), findsNothing);
      expect(find.text('Song 1'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('names that are too long are cut', (tester) async {
      final long = 'A very long name that goes on ' * 8;
      final song = newSong(
        1,
        extra: {
          'Name': long,
          'Artists': [long, long],
          'Album': long,
        },
      );
      final ctx = await _openPage(
        tester,
        newAlbum(1),
        MusicServer(
          answers: {
            'GET /Items/al1': newAlbum(
              1,
              extra: {
                'Name': long,
                'AlbumArtists': [
                  {'Id': 'ar1', 'Name': long},
                ],
              },
            ),
            'GET /Items/s1': song,
            'GET /Items': newPage([song]),
          },
        ),
      );
      await ctx.shoot('music-long-names');
      await ctx.press([select]);
      await ctx.shoot('music-long-names-playing');

      expect(tester.takeException(), isNull);
      await ctx.finish();
    });
  });

  group('artist', () {
    testWidgets('shows songs and albums, and all songs as a list', (tester) async {
      final ctx = await _openPage(tester, const {'Id': 'ar1', 'Name': 'Ada', 'Type': 'MusicArtist'});
      expect(find.text('Songs'), findsOneWidget);
      expect(shownSongs(tester), ['Song 1', 'Song 2', 'Song 3']);

      await ctx.press([right, right, right, select]);

      expect(find.byType(MusicListScreen), findsOneWidget);
      expect(_lastList(ctx, 'Audio')['artistIds'], 'ar1');
      expect(focusedSong(tester), 'Song 1');
      await ctx.finish();
    });

    testWidgets('plays and shuffles only the songs that a list is narrowed down to', (tester) async {
      final ctx = await _openPage(tester, const {'Id': 'ar1', 'Name': 'Ada', 'Type': 'MusicArtist'});
      await ctx.press([right, right, right, select]);
      final all = ctx.server.answers['GET /Items']! as Object? Function(ApiRequest);
      ctx.server.answers['GET /Items'] = (ApiRequest request) =>
          request.uri.queryParameters.containsKey('filters') ? newPage([newSong(2)]) : all(request);
      await ctx.chooseTool('Filter');
      await ctx.press([select, select]);
      await ctx.back();
      await ctx.back();
      expect(shownSongs(tester), ['Song 2']);

      await ctx.chooseTool('Shuffle');
      expect(_lastList(ctx, 'Audio')['filters'], 'IsFavorite');
      await ctx.back();
      await ctx.chooseTool('Play');

      expect(ctx.session.player.queue.state.value.entries.map((entry) => entry.item.id), ['s2']);
      await ctx.finish();
    });

    testWidgets('selecting an album in a row opens it', (tester) async {
      final ctx = await _openPage(tester, const {'Id': 'ar1', 'Name': 'Ada', 'Type': 'MusicArtist'});

      await ctx.press([down, down, down, down]);
      expect(_focusedCard(tester), 'Harbour');
      await ctx.press([select]);

      expect(find.byType(AlbumScreen), findsOneWidget);
      await ctx.finish();
    });
  });

  for (final (place, steps) in [
    // Types an A, and goes past the end of its row to what was found.
    (
      'the search',
      [
        [up, left, select],
        [select],
        [right, right, right, right, right, right],
      ],
    ),
    // Playlists stand above the artists.
    (
      'the favourites',
      [
        [up, right, right, select],
        [down],
      ],
    ),
  ]) {
    testWidgets('artists, albums and songs from $place open the screens for music', (tester) async {
      final ctx = await _start(tester);

      for (final keys in steps) {
        await ctx.press(keys);
      }
      expect(_focusedCard(tester), 'Ada');
      await ctx.press([select]);
      expect(find.byType(ArtistScreen), findsOneWidget);

      await ctx.back();
      await ctx.press([down, select]);
      expect(find.byType(AlbumScreen), findsOneWidget);

      await ctx.back();
      await ctx.press([down, select]);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await ctx.finish();
    });
  }

  testWidgets('a song on its own starts a mix', (tester) async {
    final ctx = await _openPage(tester, newSong(1));

    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(ctx.server.to('/Items/s1/InstantMix'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('an album can be added to what plays', (tester) async {
    final ctx = await _start(tester);
    await ctx.openLibrary(tab: 1);
    await ctx.playSongs(2);
    await ctx.back();

    await ctx.hold(select);
    await ctx.choose('Play next');

    expect(find.text('Plays next'), findsOneWidget);
    expect(ctx.session.player.queue.state.value.entries.map((entry) => entry.item.id), ['s1', 's1', 's2', 's3', 's2']);
    await ctx.settle(noticeDuration);
    await ctx.finish();
  });

  testWidgets('the play key starts the album under the remote', (tester) async {
    final ctx = TestContext(tester, MusicServer().all());
    await ctx.start();
    await ctx.openLibrary(tab: 1);

    await ctx.press([playKey]);

    expect(ctx.session.music.song.value?.id, 's1');
    await ctx.finish();
  });

  testWidgets('a phone that shows a song gets its album', (tester) async {
    final ctx = TestContext(tester, MusicServer().all());
    await ctx.start();

    ctx.socket.emit(SessionMessageType.generalCommand, {
      'Name': 'DisplayContent',
      'Arguments': {'ItemId': 's1', 'ItemType': 'Audio', 'ItemName': 'Song 1'},
    });
    await ctx.settle();

    expect(find.byType(AlbumScreen), findsOneWidget);
    expect(find.byType(DetailsScreen), findsNothing);
    expect(ctx.session.music.song.value, isNull);
    await ctx.finish();
  });
}
