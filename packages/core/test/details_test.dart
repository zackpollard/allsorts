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

          expect((await sut.load('e1')).following?.id, following);
        });
      }

      test('does without the next one when it does not come', () async {
        final (sut, _, _) = newSut({
          'GET /Items/e1': episode({'Played': true}),
        });

        expect((await sut.load('e1')).following, isNull);
      });
    });

    test('starts with the version the server puts first', () async {
      final (sut, _, _) = newSut({'GET /Items/m1': film, 'GET /Items/m1-4k': other});

      final details = await sut.load('m1');

      expect((details.item.id, details.version.id), ('m1', 'm1-4k'));
      expect(details.version.isInProgress, isTrue);
    });

    test('starts with the version this device plays best', () async {
      MediaSourceInfo? findOwn(BaseItemDto item) => item.mediaSources.last;
      final (sut, _, _) = newSut({'GET /Items/m1': film, 'GET /Items/m1-4k': other}, findVersion: findOwn);

      expect((await sut.load('m1')).version.id, 'm1');
      expect((await sut.load('m1', versionId: 'm1-4k')).version.id, 'm1-4k');
    });

    test('asks once when the wanted version is the item itself', () async {
      final (sut, server, _) = newSut({'GET /Items/m1': film});

      expect((await sut.load('m1', versionId: 'm1')).version.id, 'm1');
      expect(server.requests, hasLength(1));
    });

    test('shows the item when the version cannot be read', () async {
      final (sut, _, logger) = newSut({'GET /Items/m1': film, 'GET /Items/m1-4k': 404});

      expect((await sut.load('m1')).version.id, 'm1');
      expect(logger.errors, hasLength(1));
    });

    test('finds the next episode of a series', () async {
      final (sut, _, _) = newSut({
        'GET /Items/s1': {'Id': 's1', 'Type': 'Series'},
        'GET /Shows/NextUp': newPage(const [
          {'Id': 'e2'},
        ]),
      });

      expect((await sut.load('s1')).nextUp?.id, 'e2');
    });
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
