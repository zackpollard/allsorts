import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

(DetailsLoader, FakeServer, MemoryLogger) newSut(
  Map<String, Object?> answers, {
  MediaSourceInfo? Function(BaseItemDto item)? findVersion,
}) {
  final server = FakeServer(answers);
  final client = server.client();
  final logger = MemoryLogger();
  final library = Library(client: client, logger: logger);
  return (
    DetailsLoader(
      client: client,
      library: library,
      collections: Collections(client: client, library: library),
      logger: logger,
      findVersion: findVersion,
    ),
    server,
    logger,
  );
}

Map<String, Object?> newPage(List<Map<String, Object?>> items) => {'Items': items, 'TotalRecordCount': items.length};

void main() {
  group('load', () {
    const film = {
      'Id': 'm1',
      'Type': 'Movie',
      'MediaSources': [
        {'Id': 'm1-4k'},
        {'Id': 'm1'},
      ],
    };
    const other = {
      'Id': 'm1-4k',
      'UserData': {'PlaybackPositionTicks': 100},
    };

    group('of an episode', () {
      Map<String, Object?> episode(Map<String, Object?> marks) => {
        'Id': 'e1',
        'Type': 'Episode',
        'SeriesId': 's1',
        'UserData': marks,
      };
      final episodes = newPage([
        {'Id': 'e1'},
        {'Id': 'e2'},
      ]);

      for (final (reason, marks, following) in [
        ('finds the one after it, once watched', {'Played': true}, 'e2'),
        ('leaves the others alone while it was not watched', {'Played': false}, null),
        ('leaves the others alone while it is watched again', {'Played': true, 'PlaybackPositionTicks': 100}, null),
      ]) {
        test(reason, () async {
          final (sut, _, _) = newSut({'GET /Items/e1': episode(marks), 'GET /Shows/s1/Episodes': episodes});

          expect((await sut.load(const BaseItemDto({'Id': 'e1'}))).following?.id, following);
        });
      }

      test('does without the next one when it does not come', () async {
        final (sut, _, _) = newSut({
          'GET /Items/e1': episode({'Played': true}),
        });

        expect((await sut.load(const BaseItemDto({'Id': 'e1'}))).following, isNull);
      });
    });

    test('starts with the version the server puts first', () async {
      final (sut, _, _) = newSut({'GET /Items/m1': film, 'GET /Items/m1-4k': other});

      final details = await sut.load(const BaseItemDto({'Id': 'm1'}));

      expect((details.item.id, details.version.id), ('m1', 'm1-4k'));
      expect(details.version.isInProgress, isTrue);
    });

    test('starts with the version this device plays best', () async {
      MediaSourceInfo? findOwn(BaseItemDto item) => item.mediaSources.last;
      final (sut, _, _) = newSut({'GET /Items/m1': film, 'GET /Items/m1-4k': other}, findVersion: findOwn);

      expect((await sut.load(const BaseItemDto({'Id': 'm1'}))).version.id, 'm1');
      expect((await sut.load(const BaseItemDto({'Id': 'm1'}), versionId: 'm1-4k')).version.id, 'm1-4k');
    });

    test('asks once when the wanted version is the item itself', () async {
      final (sut, server, _) = newSut({'GET /Items/m1': film});

      expect((await sut.load(const BaseItemDto({'Id': 'm1'}), versionId: 'm1')).version.id, 'm1');
      expect(server.requests, hasLength(1));
    });

    test('shows the item when the version cannot be read', () async {
      final (sut, _, logger) = newSut({'GET /Items/m1': film, 'GET /Items/m1-4k': 404});

      expect((await sut.load(const BaseItemDto({'Id': 'm1'}))).version.id, 'm1');
      expect(logger.errors, hasLength(1));
    });

    group('of a series', () {
      const series = {'Id': 's1', 'Type': 'Series'};
      final nextUp = newPage(const [
        {'Id': 'e2'},
      ]);

      for (final (name, card, early) in [
        ('asks for the next episode at the same time as for the title', series, 1),
        ('asks for the next episode afterwards when the card does not say what it is', {'Id': 's1'}, 0),
      ]) {
        test(name, () async {
          final title = Completer<Object?>();
          final (sut, server, _) = newSut({'GET /Items/s1': title, 'GET /Shows/NextUp': nextUp});

          final details = sut.load(BaseItemDto(card));
          await pumpEventQueue();
          expect(server.to('/Shows/NextUp'), hasLength(early));
          title.complete(series);

          expect((await details).nextUp?.id, 'e2');
          expect(server.to('/Shows/NextUp'), hasLength(1));
        });
      }

      test('does without the next episode when that does not come', () async {
        final (sut, _, logger) = newSut({'GET /Items/s1': series, 'GET /Shows/NextUp': 500});

        expect((await sut.load(const BaseItemDto(series))).nextUp, isNull);
        expect(logger.errors, hasLength(1));
      });

      for (final next in [nextUp, const ServerUnreachable('')]) {
        test(
          'says what is wrong with the title itself, while the next episode ${next is Exception ? 'fails too' : 'comes'}',
          () async {
            final (sut, _, _) = newSut({'GET /Items/s1': const ServerUnreachable(''), 'GET /Shows/NextUp': next});

            await expectLater(sut.load(const BaseItemDto(series)), throwsA(isA<ServerUnreachable>()));
          },
        );
      }

      test('has no next episode when it turns out to be a film', () async {
        final (sut, _, _) = newSut({
          'GET /Items/s1': {'Id': 's1', 'Type': 'Movie'},
          'GET /Shows/NextUp': nextUp,
        });

        expect((await sut.load(const BaseItemDto(series))).nextUp, isNull);
      });
    });
  });

  group('loadSeason', () {
    const season = {'Id': 'season', 'SeriesId': 's1'};
    final episodes = newPage(const [
      {'Id': 'e1'},
    ]);

    for (final (name, card, early) in [
      ('asks for the episodes at the same time as for the season', season, 1),
      ('asks for the episodes afterwards when the card does not name the series', {'Id': 'season'}, 0),
    ]) {
      test(name, () async {
        final title = Completer<Object?>();
        final (sut, server, _) = newSut({'GET /Items/season': title, 'GET /Shows/s1/Episodes': episodes});

        final loading = sut.loadSeason(BaseItemDto(card));
        await pumpEventQueue();
        expect(server.to('/Shows/s1/Episodes'), hasLength(early));
        title.complete(season);

        final loaded = await loading;
        expect((loaded.season.id, loaded.episodes.single.id), ('season', 'e1'));
        expect(server.to('/Shows/s1/Episodes').single.uri.queryParameters, containsPair('seasonId', 'season'));
      });
    }

    for (final (name, title, answer) in [
      ('the season', const ServerUnreachable(''), Completer<Object?>()),
      ('the episodes', Completer<Object?>(), const ServerUnreachable('')),
    ]) {
      test('says at once what is wrong with $name', () async {
        final (sut, _, _) = newSut({'GET /Items/season': title, 'GET /Shows/s1/Episodes': answer});

        await expectLater(sut.loadSeason(const BaseItemDto(season)), throwsA(isA<ServerUnreachable>()));
      });
    }
  });

  group('findSeason', () {
    const seasons = [
      BaseItemDto({'Id': 'specials', 'IndexNumber': 0}),
      BaseItemDto({'Id': 'one', 'IndexNumber': 1}),
      BaseItemDto({'Id': 'unknown'}),
    ];
    for (final (name, episode, place) in [
      ('goes by the id', {'SeasonId': 'one', 'ParentIndexNumber': 0}, 1),
      (
        'goes by the number when the season is listed under another id',
        {'SeasonId': 'one-b', 'ParentIndexNumber': 1},
        1,
      ),
      ('does not take a season without a number for that of an episode without one', {'SeasonId': 'other'}, -1),
      ('finds nothing for a season that is not listed', {'SeasonId': 'two', 'ParentIndexNumber': 2}, -1),
    ]) {
      test(name, () => expect(findSeason(seasons, BaseItemDto(episode)), place));
    }
  });

  group('foldAround', () {
    for (final (name, current, count, first, end) in [
      ('shows all of a short list', 5, 6, 4, 6),
      ('begins at the start when that is near', 3, 12, 0, 12),
      ('begins right before the current one when more came before it', 4, 12, 3, 12),
      ('ends where there would be too many', 0, 100, 0, episodesAtOnce),
      ('hides no few at the end', 0, episodesAtOnce + fewestFolded - 1, 0, episodesAtOnce + fewestFolded - 1),
      ('hides something at both ends', 50, 100, 49, 49 + episodesAtOnce),
      ('has nothing to show of nothing', 0, 0, 0, 0),
    ]) {
      test(name, () => expect(foldAround(current, count: count), (first: first, end: end)));
    }
  });

  test('tracks puts what is in the file first, then forced and default ones', () {
    const item = BaseItemDto({
      'Id': 'm1',
      'MediaSources': [
        {
          'Id': 'm1',
          'MediaStreams': [
            {'Index': 0, 'Type': 'Subtitle', 'IsExternal': true, 'IsDefault': true},
            {'Index': 1, 'Type': 'Video'},
            {'Index': 2, 'Type': 'Subtitle'},
            {'Index': 3, 'Type': 'Subtitle', 'IsDefault': true},
            {'Index': 4, 'Type': 'Subtitle', 'IsForced': true},
            {'Index': 5, 'Type': 'Subtitle'},
          ],
        },
      ],
    });
    const sut = ItemDetails(item: item, version: item);

    expect(sut.tracks(MediaStreamType.subtitle).map((stream) => stream.index), [4, 3, 2, 5, 0]);
    expect(sut.tracks(MediaStreamType.audio), isEmpty);
  });

  group('loadRelated', () {
    test('asks for what a film can have, and leaves out what fails', () async {
      final (sut, server, logger) = newSut({
        'GET /Items/m1/SpecialFeatures': 500,
        'GET /Items/m1/Collections': newPage(const [
          {'Id': 'c1'},
        ]),
        'GET /Items/m1/Similar': newPage(const [
          {'Id': 'm2'},
        ]),
      });

      final related = await sut.loadRelated(
        const BaseItemDto({'Id': 'm1', 'Type': 'Movie', 'SpecialFeatureCount': 2}),
        hasLiveTv: true,
      );

      expect(related.collections.single.id, 'c1');
      expect(related.similar.single.id, 'm2');
      expect(server.to('/Items/m1/Similar').single.uri.queryParametersAll['fields'], contains('Taglines'));
      expect([...related.extras, ...related.seasons, ...related.programs], isEmpty);
      expect(logger.errors, hasLength(1));
      expect(server.requests, hasLength(3));
    });

    test('keeps what was known of what fails, and says when the server was lost', () async {
      for (final (failure, isComplete) in [(const ServerUnreachable(''), false), (404, true)]) {
        final (sut, _, _) = newSut({
          'GET /Shows/s1/Seasons': failure,
          'GET /Items/s1/Collections': newPage(const [
            {'Id': 'c1'},
          ]),
          'GET /Items/s1/Similar': newPage(const [
            {'Id': 's2'},
          ]),
        });

        final related = await sut.loadRelated(
          const BaseItemDto({'Id': 's1', 'Type': 'Series'}),
          known: const RelatedItems(
            seasons: [
              BaseItemDto({'Id': 'season'}),
            ],
            similar: [
              BaseItemDto({'Id': 's3'}),
            ],
          ),
        );

        expect(related.seasons.single.id, 'season');
        expect(related.similar.single.id, 's2');
        expect(related.isComplete, isComplete);
      }
    });

    for (final hasLiveTv in [true, false]) {
      test('${hasLiveTv ? 'asks' : 'does not ask'} when a series is on TV', () async {
        final (sut, server, _) = newSut({
          'GET /Shows/s1/Seasons': newPage(const [
            {'Id': 'season'},
          ]),
          'GET /LiveTv/Programs': newPage(const [
            {'Id': 'p1'},
          ]),
        });

        final related = await sut.loadRelated(const BaseItemDto({'Id': 's1', 'Type': 'Series'}), hasLiveTv: hasLiveTv);

        expect(related.seasons.single.id, 'season');
        expect(related.programs, hasLength(hasLiveTv ? 1 : 0));
        expect(server.to('/LiveTv/Programs'), hasLength(hasLiveTv ? 1 : 0));
      });
    }

    test('hands over the seasons without waiting for the rest', () async {
      final similar = Completer<Object?>();
      final (sut, _, _) = newSut({
        'GET /Shows/s1/Seasons': newPage(const [
          {'Id': 'season'},
        ]),
        'GET /Items/s1/Similar': similar,
      });
      final handed = <String?>[];

      final loading = sut.loadRelated(
        const BaseItemDto({'Id': 's1', 'Type': 'Series'}),
        onSeasons: (seasons) => handed.addAll(seasons.map((season) => season.id)),
      );
      await pumpEventQueue();
      expect(handed, ['season']);
      similar.complete(newPage(const []));

      expect((await loading).seasons.single.id, 'season');
      expect(handed, ['season']);
    });

    test('finds the seasons next to an episode', () async {
      final (sut, _, _) = newSut({
        'GET /Shows/s1/Seasons': newPage(const [
          {'Id': 'season'},
        ]),
      });

      final related = await sut.loadRelated(const BaseItemDto({'Id': 'e1', 'Type': 'Episode', 'SeriesId': 's1'}));

      expect(related.seasons.single.id, 'season');
    });

    test('finds the other comics of a series, unless it has only one', () async {
      Map<String, Object?> newComic(String id) => {'Id': id, 'Type': 'Book', 'SeriesName': 'Cranes', 'ParentId': 'f'};
      for (final (ids, volumes) in [
        (['b1', 'b2'], ['b1', 'b2']),
        (['b1'], isEmpty),
      ]) {
        final (sut, _, _) = newSut({
          'GET /Items': newPage([...ids.map(newComic)]),
        });

        final related = await sut.loadRelated(BaseItemDto(newComic('b1')));

        expect(related.volumes.map((volume) => volume.id), volumes);
      }
    });
  });

  test('getTrailers asks for the ones on the server', () async {
    final (sut, _, _) = newSut({
      'GET /Items/m1/LocalTrailers': const <Object?>[
        {'Id': 't1'},
      ],
    });

    expect((await sut.getTrailers('m1')).single.id, 't1');
  });
}
