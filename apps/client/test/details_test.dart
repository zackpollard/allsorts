import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/details/details_heading.dart';
import 'package:client/screens/details/season_screen.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/scope.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

Map<String, Object?> _newSource(String id, {required String name}) => {
  'Id': id,
  'Name': name,
  'Container': 'mkv',
  'SupportsDirectPlay': true,
  'DefaultAudioStreamIndex': 1,
  'MediaStreams': [
    {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
    {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'DisplayTitle': 'English $name'},
    {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'DisplayTitle': 'French $name'},
    {'Type': 'Subtitle', 'Index': 3, 'Codec': 'subrip', 'DisplayTitle': 'Dutch', 'DeliveryMethod': 'Encode'},
  ],
};

Map<String, Object?> _newEpisode(int season, int number, {Map<String, Object?> extra = const {}}) => {
  ...newFilm(season * 10 + number),
  'Id': 'e$season$number',
  'Name': 'Chapter $season.$number',
  'Type': 'Episode',
  'SeriesId': 'series',
  'SeriesName': 'Harbour',
  'SeasonId': 'season$season',
  'ParentIndexNumber': season,
  'IndexNumber': number,
  ...extra,
};

Map<String, Object?> _newSeason(int number) => {
  'Id': 'season$number',
  'Name': 'Season $number',
  'Type': 'Season',
  'SeriesId': 'series',
  'SeriesName': 'Harbour',
};

const _series = <String, Object?>{'Id': 'series', 'Name': 'Harbour', 'Type': 'Series', 'ChildCount': 2};

final _unaired = _newEpisode(
  2,
  3,
  extra: {'LocationType': 'Virtual', 'PremiereDate': '2099-03-05T00:00:00Z', 'MediaSources': null},
);

final _seriesAnswers = <String, Object?>{
  'GET /Shows/NextUp': (ApiRequest request) =>
      newPage([if (request.uri.queryParameters['seriesId'] == 'series') _newEpisode(1, 2)]),
  'GET /Shows/series/Seasons': newPage([_newSeason(1), _newSeason(2)]),
  'GET /Shows/series/Episodes': (ApiRequest request) => newPage(switch (request.uri.queryParameters['seasonId']) {
    'season2' => [_newEpisode(2, 1), _newEpisode(2, 2), _unaired],
    _ => [_newEpisode(1, 1), _newEpisode(1, 2)],
  }),
  for (final season in [1, 2]) ...{
    'GET /Items/season$season': _newSeason(season),
    for (final number in [1, 2]) ...{
      'GET /Items/e$season$number': _newEpisode(season, number),
      'POST /Items/e$season$number/PlaybackInfo': {'MediaSources': _newEpisode(season, number)['MediaSources']},
    },
  },
};

Map<String, Object?> _lastPlan(TestContext ctx, String id) =>
    ctx.server.to('/Items/$id/PlaybackInfo').last.body! as Map<String, Object?>;

Object? _lastStarted(TestContext ctx) =>
    (ctx.server.to('/Sessions/Playing').last.body! as Map<String, Object?>)['ItemId'];

String _focusedCard(WidgetTester tester) => tester
    .widgetList<ItemCard>(find.byType(ItemCard))
    .where((card) => card.isFocused)
    .map((card) => card.item.id!)
    .single;

String _openPage(WidgetTester tester) => tester.widget<DetailsScreen>(find.byType(DetailsScreen)).itemId;

void main() {
  group('the facts', () {
    setUpAll(TestContext.loadRealText);
    final now = DateTime(2026, 1, 1, 20);
    final halfSeen = newFilm(
      1,
      extra: {
        'OfficialRating': 'PG',
        'CommunityRating': 7.25,
        'CriticRating': 80,
        'Video3DFormat': 'FullTopAndBottom',
        'MediaStreams': const [
          {'Type': 'Video', 'Width': 3840, 'Height': 2160, 'VideoRange': 'HDR'},
        ],
        'UserData': {'PlaybackPositionTicks': const Duration(minutes: 30).inTicks},
      },
    );
    const series = <String, Object?>{
      'Type': 'Series',
      'ProductionYear': 2020,
      'EndDate': '2023-01-01T00:00:00Z',
      'Status': 'Ended',
      'ChildCount': 3,
      'RunTimeTicks': 1000,
    };
    final cases = [
      (
        'end a film half seen when the rest is over',
        halfSeen,
        ['2001', '1h 30m', 'PG', '7.3', '80% of critics', '4K', 'HDR', '3D', 'Ends at 9:00 pm'],
      ),
      ('count the seasons of a series', series, ['2020–2023', '3 seasons']),
      ('say that an episode is not there', _unaired, ['S2 E3', 'March 5, 2099', 'Not aired yet']),
    ];
    for (final (name, item, facts) in cases) {
      test(name, () => expect([for (final fact in describeFacts(BaseItemDto(item), now: now)) fact.text], facts));
    }
  });

  testWidgets('an episode comes with the tracks chosen for its series, and says so', (tester) async {
    final sources = [_newSource('e11', name: 'one')];
    final episode = _newEpisode(1, 1, extra: {'MediaSources': sources});
    final ctx = await TestContext.onPageOf(
      tester,
      episode,
      {
        ..._seriesAnswers,
        'GET /Items/e11': episode,
        'POST /Items/e11/PlaybackInfo': {'MediaSources': sources},
      },
      (person) => person.rememberTracks(
        'series',
        const SeriesTracks(
          audio: TrackTraits(title: 'French one', place: 1),
          subtitle: TrackTraits(title: 'Dutch', place: 0),
        ),
      ),
    );

    expect(find.text('Audio: French one'), findsOneWidget);
    expect(find.text('Subtitles: Dutch'), findsOneWidget);
    await ctx.press([select]);

    expect(_lastPlan(ctx, 'e11'), containsPair('AudioStreamIndex', 2));
    expect(_lastPlan(ctx, 'e11'), containsPair('SubtitleStreamIndex', 3));
    await ctx.finish();
  });

  group('a film', () {
    testWidgets('plays with the audio and subtitles chosen first', (tester) async {
      final sources = [_newSource('m1', name: 'one')];
      final ctx = await TestContext.onPageOf(tester, newFilm(1, extra: {'MediaSources': sources}), {
        'POST /Items/m1/PlaybackInfo': {'MediaSources': sources},
      });

      await ctx.press([down, select, down, select]);
      expect(find.text('Audio: French one'), findsOneWidget);
      await ctx.press([right, select, down, select]);
      expect(find.text('Subtitles: Dutch'), findsOneWidget);
      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

      expect(_lastPlan(ctx, 'm1'), containsPair('AudioStreamIndex', 2));
      expect(_lastPlan(ctx, 'm1'), containsPair('SubtitleStreamIndex', 3));
      await ctx.finish();
    });

    testWidgets('shows from the start which audio plays without converting it', (tester) async {
      final source = {
        ..._newSource('m1', name: 'one'),
        'DefaultAudioStreamIndex': 1,
        'MediaStreams': [
          {'Type': 'Audio', 'Index': 1, 'Codec': 'truehd', 'Channels': 8, 'Language': 'eng', 'DisplayTitle': 'Atmos'},
          {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'Channels': 6, 'Language': 'eng', 'DisplayTitle': 'AAC'},
        ],
      };
      final ctx = await TestContext.onPageOf(
        tester,
        newFilm(
          1,
          extra: {
            'MediaSources': [source],
          },
        ),
        {
          'POST /Items/m1/PlaybackInfo': {
            'MediaSources': [source],
          },
        },
      );

      expect(find.text('Audio: AAC'), findsOneWidget);
      await ctx.press([select]);

      expect(_lastPlan(ctx, 'm1'), containsPair('AudioStreamIndex', 2));
      await ctx.finish();
    });

    testWidgets('forgets the tracks when another version is chosen, and goes on where that was left', (tester) async {
      final sources = [_newSource('m1', name: 'HD'), _newSource('big', name: '4K')];
      final film = newFilm(1, extra: {'MediaSources': sources});
      final ctx = await TestContext.onPageOf(tester, film, {
        'GET /Items/big': {
          ...film,
          'Id': 'big',
          'UserData': {'PlaybackPositionTicks': const Duration(minutes: 5).inTicks},
        },
        'POST /Items/big/PlaybackInfo': {'MediaSources': sources},
        'POST /Items/m1/PlaybackInfo': {'MediaSources': sources},
      });
      await ctx.press([down, right, select, down, select]);
      expect(find.text('Audio: French HD'), findsOneWidget);

      await ctx.press([left, select, down, select]);

      expect(find.text('Version: 4K'), findsOneWidget);
      expect(find.text('Audio: English 4K'), findsOneWidget);
      expect(find.text('Resume from 5:00'), findsOneWidget);
      await ctx.press([up, select]);
      expect(_lastPlan(ctx, 'm1'), containsPair('MediaSourceId', 'big'));
      expect(ctx.platform.player.sessions.single.log, contains('seek 300'));
      await ctx.finish();
    });

    testWidgets('goes on a little before the place it shows, for someone who wants that', (tester) async {
      final sources = [_newSource('m1', name: 'one')];
      final film = newFilm(
        1,
        extra: {
          'MediaSources': sources,
          'UserData': {'PlaybackPositionTicks': const Duration(minutes: 5).inTicks},
        },
      );
      final ctx = await TestContext.onPageOf(tester, film, {
        'POST /Items/m1/PlaybackInfo': {'MediaSources': sources},
      });
      ctx.session.preferences.resumeStepBack.value = 10;

      expect(find.text('Resume from 5:00'), findsOneWidget);
      await ctx.press([select]);

      expect(ctx.platform.player.sessions.single.log, contains('seek 290'));
      await ctx.finish();
    });

    testWidgets('keeps the tracks that were chosen when a file with subtitles is gone', (tester) async {
      Map<String, Object?> newSource({required bool hasFile}) => {
        ..._newSource('m1', name: 'one'),
        'MediaStreams': [
          if (hasFile)
            {'Type': 'Subtitle', 'Index': 0, 'DisplayTitle': 'Danish', 'IsExternal': true, 'Path': '/one.srt'},
          {'Type': 'Audio', 'Index': hasFile ? 1 : 0, 'Codec': 'aac', 'DisplayTitle': 'English'},
          {'Type': 'Audio', 'Index': hasFile ? 2 : 1, 'Codec': 'aac', 'DisplayTitle': 'French'},
          {'Type': 'Subtitle', 'Index': hasFile ? 3 : 2, 'Codec': 'subrip', 'DisplayTitle': 'Dutch'},
        ],
      };
      Map<String, Object?> newFilmWith({required bool hasFile}) => newFilm(
        1,
        extra: {
          'MediaSources': [newSource(hasFile: hasFile)],
        },
      );
      for (final (choice, index) in [('Dutch', 2), ('Off', noSubtitles)]) {
        final ctx = await TestContext.onPageOf(tester, newFilmWith(hasFile: true), {
          'POST /Items/m1/PlaybackInfo': newFilmWith(hasFile: false),
          'POST /UserFavoriteItems/m1': <String, Object?>{},
        });
        await ctx.press([down, select, down, select, right, select]);
        await ctx.choose(choice);

        ctx.server.answers['GET /Items/m1'] = newFilmWith(hasFile: false);
        await ctx.press([up, right, right, select, left, left]);

        expect(find.text('Audio: French'), findsOneWidget);
        expect(find.text('Subtitles: $choice'), findsOneWidget);
        await ctx.press([select]);
        expect(_lastPlan(ctx, 'm1'), containsPair('AudioStreamIndex', 1));
        expect(_lastPlan(ctx, 'm1'), containsPair('SubtitleStreamIndex', index));
        await ctx.finish();
      }
    });

    testWidgets('is the favourite itself, whichever version is on show', (tester) async {
      final sources = [_newSource('big', name: '4K'), _newSource('m1', name: 'HD')];
      final film = newFilm(1, extra: {'MediaSources': sources});
      final ctx = await TestContext.onPageOf(tester, film, {
        'GET /Items/big': {...film, 'Id': 'big'},
        'POST /UserFavoriteItems/m1': <String, Object?>{},
        'DELETE /UserFavoriteItems/m1': <String, Object?>{},
      });
      expect(find.text('Version: 4K'), findsOneWidget);

      ctx.server.answers['GET /Items/m1'] = {
        ...film,
        'UserData': const {'IsFavorite': true},
      };
      await ctx.press([right, right, select]);
      expect(ctx.server.changes, ['POST /UserFavoriteItems/m1']);
      await ctx.press([select]);

      expect(ctx.server.changes.last, 'DELETE /UserFavoriteItems/m1');
      await ctx.finish();
    });

    testWidgets('starts at the scene that is chosen', (tester) async {
      final ctx = await TestContext.onPageOf(
        tester,
        newFilm(
          1,
          extra: {
            'Chapters': [
              for (final minute in [0, 10, 20])
                {'Name': 'Scene $minute', 'StartPositionTicks': Duration(minutes: minute).inTicks, 'ImageTag': 'x'},
            ],
          },
        ),
      );

      await ctx.press([down, down, right, select]);

      expect(ctx.platform.player.sessions.single.log, contains('seek 600'));
      await ctx.finish();
    });

    testWidgets('plays its trailer and extras from the server', (tester) async {
      final trailer = {...newFilm(70), 'Type': 'Trailer', 'ExtraType': 'Trailer'};
      final scene = {...newFilm(71), 'Name': 'The lost ending', 'Type': 'Video', 'ExtraType': 'DeletedScene'};
      final ctx = await TestContext.onPageOf(
        tester,
        newFilm(1, extra: const {'LocalTrailerCount': 1, 'SpecialFeatureCount': 1}),
        {
          'GET /Items/m1/LocalTrailers': [trailer],
          'GET /Items/m1/SpecialFeatures': [scene],
        },
      );

      await ctx.press([right, select]);
      expect(_lastStarted(ctx), 'm70');
      await ctx.back();
      await ctx.back();
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.press([down, down]);
      expect(find.text('Deleted scene'), findsOneWidget);
      await ctx.press([select]);

      expect(_lastStarted(ctx), 'm71');
      await ctx.finish();
    });

    testWidgets('has nothing to open when nothing more is known', (tester) async {
      final ctx = await TestContext.onPageOf(tester, newFilm(1));

      await ctx.press([up, select]);

      expect(find.text('More about this'), findsNothing);
      expect(find.text('Manage people'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says who made it, and where else there is a trailer', (tester) async {
      final ctx = await TestContext.onPageOf(
        tester,
        newFilm(
          1,
          extra: const {
            'Overview': 'A boat comes in.',
            'Studios': [
              {'Id': 's', 'Name': 'North Pier'},
            ],
            'RemoteTrailers': [
              {'Url': 'https://www.youtube.com/watch?v=abc'},
            ],
          },
        ),
      );

      await ctx.press([up, select]);

      expect(find.text('A boat comes in.'), findsOneWidget);
      expect(find.text('North Pier'), findsOneWidget);
      expect(find.textContaining('youtu.be/abc'), findsOneWidget);
      await ctx.finish();
    });

    group('with a trailer on YouTube', () {
      const links = {
        'RemoteTrailers': [
          {'Url': 'https://www.youtube.com/watch?v=abc'},
        ],
      };

      /// On a device that can open other apps, or not.
      Future<TestContext> open(
        WidgetTester tester,
        FakeApps? apps, {
        Map<String, Object?> extra = const {},
        FakeCar? car,
      }) async {
        final ctx = TestContext(tester, {
          'GET /Items/Latest': [newFilm(1)],
          'GET /Items/m1': newFilm(1, extra: {...links, ...extra}),
          'GET /Items/m1/LocalTrailers': [
            {...newFilm(70), 'Type': 'Trailer'},
          ],
        });
        ctx.platform
          ..otherApps = apps
          ..car = car;
        await ctx.start();
        await ctx.press([down, select]);
        return ctx;
      }

      testWidgets('opens it there', (tester) async {
        final apps = FakeApps();
        final ctx = await open(tester, apps);

        await ctx.press([right]);
        expect(ctx.isHighlighted('Trailer'), isTrue);
        await ctx.press([select]);

        expect(apps.opened.map((page) => '$page'), ['https://www.youtube.com/watch?v=abc']);
        expect(ctx.platform.player.sessions, isEmpty);
        expect(find.textContaining('youtu.be'), findsNothing);
        await ctx.finish();
      });

      testWidgets('is on an open page only while the screen it is on lets another app open', (tester) async {
        final ctx = await open(tester, FakeApps(), car: FakeCar(CarState.away));
        final trailer = find.text('Trailer');
        expect(trailer, findsOneWidget);

        ctx.platform
          ..otherApps = null
          ..car!.state.value = CarState.moving;
        await ctx.settle();
        expect(trailer, findsNothing);

        ctx.platform
          ..otherApps = FakeApps()
          ..car!.state.value = CarState.away;
        await ctx.settle();
        expect(trailer, findsOneWidget);
        await ctx.finish();
      });

      testWidgets('takes no PIN from someone who comes back from it', (tester) async {
        final ctx = await open(tester, FakeApps());
        final accounts = ctx.services.accounts;
        await accounts.update(accounts.active.value!, (known) => known.copyWith(pin: () => '1234'));

        await ctx.press([right, select]);
        hideApp(tester);
        await ctx.settle(const Duration(minutes: 11));
        showApp(tester);
        await ctx.press([left]);

        expect(ctx.isHighlighted('Play'), isTrue);
        await ctx.finish();
      });

      testWidgets('shows the address when it does not open', (tester) async {
        final ctx = await open(tester, FakeApps()..canOpen = false);

        await ctx.press([right, select]);

        expect(find.textContaining('youtu.be/abc'), findsOneWidget);
        await ctx.shoot('trailer-failed');
        await ctx.finish();
      });

      testWidgets('takes a PIN from whoever comes back when it did not open', (tester) async {
        final ctx = await open(tester, FakeApps()..canOpen = false);
        final accounts = ctx.services.accounts;
        await accounts.update(accounts.active.value!, (known) => known.copyWith(pin: () => '1234'));

        await ctx.press([right, select]);
        hideApp(tester);
        await ctx.settle(const Duration(minutes: 2));
        showApp(tester);
        await ctx.settle();

        expect(accounts.active.value, isNull);
        await ctx.finish();
      });

      testWidgets('plays the one on the server instead', (tester) async {
        final apps = FakeApps();
        final ctx = await open(tester, apps, extra: const {'LocalTrailerCount': 1});

        await ctx.press([right, select]);

        expect(_lastStarted(ctx), 'm70');
        expect(apps.opened, isEmpty);
        await ctx.finish();
      });

      testWidgets('has no button for it where nothing else can be opened', (tester) async {
        final ctx = await open(tester, null);

        expect(find.text('Trailer'), findsNothing);
        await ctx.finish();
      });
    });

    testWidgets('has numbers on its other parts', (tester) async {
      final ctx = await TestContext.onPageOf(tester, newFilm(1, extra: const {'PartCount': 3}), {
        'GET /Videos/m1/AdditionalParts': newPage([newFilm(80), newFilm(81)]),
      });

      expect(find.text('Part 2'), findsOneWidget);
      expect(find.text('Part 3'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('stays on the button when the page loads again', (tester) async {
      final ctx = await TestContext.onPageOf(tester, newFilm(1), {'POST /UserPlayedItems/m1': <String, Object?>{}});
      ctx.server.answers['GET /Items/m1'] = newFilm(
        1,
        extra: const {
          'UserData': {'Played': true},
        },
      );

      await ctx.press([right, select]);
      expect(ctx.server.changes, ['POST /UserPlayedItems/m1']);
      ctx.server.answers['DELETE /UserPlayedItems/m1'] = <String, Object?>{};
      await ctx.press([select]);

      expect(ctx.server.changes.last, 'DELETE /UserPlayedItems/m1');
      await ctx.finish();
    });

    testWidgets('has no play button for someone who may not play', (tester) async {
      final ctx = await TestContext.onPageOf(tester, newFilm(1), {
        'GET /Users/Me': const {
          'Id': 'u1',
          'Policy': {'EnableMediaPlayback': false},
        },
      });

      expect(find.text('Play'), findsNothing);
      expect(find.text('Audio: English'), findsNothing);
      expect(find.text('Watched'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('a series', () {
    testWidgets('plays the episode that is next', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, _seriesAnswers);
      expect(find.text('Play S1 E2'), findsOneWidget);

      await ctx.press([select]);

      expect(_lastStarted(ctx), 'e12');
      await ctx.finish();
    });

    testWidgets('does not start once someone has gone elsewhere, or a second time', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, _seriesAnswers);
      final answer = ctx.server.answers['GET /Shows/series/Episodes'];
      final slow = Completer<Object?>();
      ctx.server.answers['GET /Shows/series/Episodes'] = slow;
      await ctx.press([right, select]);
      await ctx.back();
      slow.complete(newPage([_newEpisode(1, 1)]));
      await ctx.settle();
      expect(find.byType(PlayerScreen), findsNothing);

      ctx.server.answers['GET /Shows/series/Episodes'] = answer;
      await ctx.press([select]);
      await ctx.press([right]);
      await tester.sendKeyEvent(select);
      await tester.sendKeyEvent(select);
      await ctx.settle();

      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('starts its episodes at the one to watch', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, _seriesAnswers);

      await ctx.press([down, down]);

      expect(_focusedCard(tester), 'e12');
      await ctx.finish();
    });

    testWidgets('gets its seasons later when the server is lost halfway', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, {
        ..._seriesAnswers,
        'GET /Shows/series/Seasons': const ServerUnreachable(''),
      });
      expect(find.text('Season 2'), findsNothing);

      ctx.server.answers['GET /Shows/series/Seasons'] = _seriesAnswers['GET /Shows/series/Seasons'];
      await tester.pump(retryDelay);
      await ctx.settle();

      expect(find.text('Season 2'), findsOneWidget);
      final requests = ctx.server.to('/Shows/series/Seasons').length;
      await tester.pump(retryDelay);
      expect(ctx.server.to('/Shows/series/Seasons'), hasLength(requests));
      await ctx.finish();
    });

    testWidgets('keeps its seasons when they do not come a second time', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, {..._seriesAnswers});
      ctx.server.answers['GET /Shows/series/Seasons'] = const ServerUnreachable('');

      await ctx.press([down]);
      SessionScope.of(tester.element(find.byType(DetailsScreen))).library.markChanged();
      await ctx.settle();

      expect(find.text('Season 2'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('goes down to the season under the highlight, however fast', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, _seriesAnswers);

      await tester.sendKeyEvent(down);
      await tester.sendKeyEvent(right);
      await ctx.press([down]);

      expect(_focusedCard(tester), 'e21');
      await ctx.finish();
    });

    testWidgets('says when an episode comes out, and does not play it', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, _seriesAnswers);
      await ctx.press([down, right, down, right, right]);
      expect(find.textContaining('5 March 2099'), findsOneWidget);

      await ctx.hold(select);

      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Play'), findsNothing);
      await ctx.finish();
    });

    testWidgets('opens a season with all its episodes, at the first one not watched', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, {
        ..._seriesAnswers,
        'GET /Shows/series/Episodes': newPage([
          _newEpisode(
            1,
            1,
            extra: const {
              'UserData': {'Played': true},
            },
          ),
          _newEpisode(1, 2, extra: const {'Overview': 'A boat comes in.'}),
        ]),
      });

      await ctx.press([down, select]);
      expect(find.byType(SeasonScreen), findsOneWidget);
      expect(find.text('A boat comes in.'), findsOneWidget);
      await ctx.press([select]);

      expect(_openPage(tester), 'e12');
      await ctx.finish();
    });

    testWidgets('leaves its episodes in one step, whichever were looked at', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _series, _seriesAnswers);
      await ctx.press([down, down, select]);
      expect(_openPage(tester), 'e12');

      await ctx.press([down, down, down, left, select]);
      expect(_openPage(tester), 'e11');
      await ctx.back();

      expect(_openPage(tester), 'series');
      expect(_focusedCard(tester), 'e12');
      await ctx.finish();
    });
  });
}
