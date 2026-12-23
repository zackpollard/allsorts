import 'package:core/core.dart';
import 'package:core/src/requests/seerr_answers.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'seerr_recordings.dart';

const _english = LanguageTag(language: 'en', country: 'GB');

OutsideTitle readTitle(String name, {LanguageTag language = _english, bool hasSpecials = false}) {
  final answer = recordedBody(name);
  final kind = name.startsWith('film') ? OutsideKind.film : OutsideKind.series;
  final title = (kind: kind, number: answer['id']! as int);
  return mapTitle(answer, title, language: language, hasSpecials: hasSpecials)!;
}

Map<String, Object?> newRequest(
  int status, {
  int id = 1,
  bool is4k = false,
  List<int> seasons = const [],
  int? season,
}) => {
  'id': id,
  'status': status,
  'is4k': is4k,
  'createdAt': '2026-12-0${id}T10:00:00.000Z',
  'requestedBy': {'id': 7, 'displayName': 'asker'},
  'seasons': [
    for (final number in seasons) {'seasonNumber': number, 'status': season ?? status},
  ],
};

void main() {
  const film = (kind: OutsideKind.film, number: 1);
  const series = (kind: OutsideKind.series, number: 1);

  group('a recorded title stands', () {
    for (final (name, normal, in4k) in [
      ('film-missing', Standing.free, Standing.free),
      ('film-there', Standing.there, Standing.free),
      ('film-there-was-requested', Standing.there, Standing.free),
      ('film-there-4k-on-its-way', Standing.there, Standing.loading),
      ('film-4k-only', Standing.free, Standing.there),
      ('film-declined', Standing.declined, Standing.free),
      ('film-failed', Standing.failed, Standing.free),
      ('film-failed-2.7.3', Standing.failed, Standing.free),
      ('film-approved-nothing-loading', Standing.approved, Standing.free),
      ('film-loading', Standing.loading, Standing.free),
      ('film-waiting', Standing.waiting, Standing.free),
      ('film-waiting-someone-else', Standing.waiting, Standing.free),
      ('film-blocked', Standing.blocked, Standing.blocked),
      ('film-without-picture', Standing.free, Standing.free),
      ('series-missing', Standing.free, Standing.free),
      ('series-there', Standing.there, Standing.free),
      ('series-season-missing', Standing.partlyThere, Standing.free),
      ('series-season-missing-2.7.3', Standing.partlyThere, Standing.free),
      ('series-episodes-missing', Standing.partlyThere, Standing.free),
      ('series-season-loading', Standing.partlyThere, Standing.free),
      ('series-loading', Standing.loading, Standing.free),
      ('series-waiting', Standing.waiting, Standing.free),
      ('series-bare', Standing.free, Standing.free),
    ]) {
      test('$name: ${normal.name}, in 4K ${in4k.name}', () {
        final title = readTitle(name);

        expect(title.normal.standing, normal);
        expect(title.in4k.standing, in4k);
      });
    }
  });

  group('the seasons of', () {
    for (final (name, standings, open) in [
      ('series-missing', const <int, Standing>{}, [1, 2, 3, 4, 5]),
      ('series-there', {1: Standing.there, 2: Standing.there}, const <int>[]),
      ('series-season-missing', {1: Standing.there, 2: Standing.there, 4: Standing.there}, [3]),
      ('series-season-missing-2.7.3', {1: Standing.there, 2: Standing.there, 4: Standing.there}, [3]),
      ('series-episodes-missing', {1: Standing.partlyThere}, const <int>[]),
      // Its list of seasons says that nobody knows anything of the second.
      ('series-season-loading', {1: Standing.there, 2: Standing.loading}, const <int>[]),
      // The third is announced, but has no episodes yet.
      ('series-waiting', {1: Standing.waiting}, [2]),
    ]) {
      test('$name are $standings', () {
        final title = readTitle(name);

        expect(title.normal.seasons, standings);
        expect(title.openSeasons(is4k: false), open);
      });
    }
  });

  group('mapReport', () {
    Map<String, Object?> newMedia(int status, {List<Object?> requests = const [], int count = 0, int status4k = 1}) => {
      'status': status,
      'status4k': status4k,
      'requests': requests,
      'downloadStatus': [
        for (var i = 0; i < count; i++) {'downloadId': '$i', 'size': 10, 'sizeLeft': 5, 'status': 'downloading'},
      ],
    };

    for (final (reason, title, media, standing) in [
      ('was deleted', film, newMedia(7), Standing.free),
      ('was approved without a request here', film, newMedia(3), Standing.approved),
      ('loads without a request here', film, newMedia(3, count: 1), Standing.loading),
      ('waits, as a card says it', film, newMedia(2), Standing.waiting),
      (
        'was asked for again after a no',
        film,
        newMedia(2, requests: [newRequest(1, id: 2), newRequest(3)]),
        Standing.waiting,
      ),
      // The download goes on when an approved request is taken back.
      ('loads though nobody wants it any more', film, newMedia(1, count: 1), Standing.free),
      ('was asked for only in 4K', film, newMedia(1, requests: [newRequest(1, is4k: true)]), Standing.free),
      (
        'has a request that waits and one that was approved',
        series,
        newMedia(3, requests: [newRequest(2), newRequest(1, id: 2)]),
        Standing.waiting,
      ),
      (
        'has a request that waits and one that loads',
        series,
        newMedia(3, count: 1, requests: [newRequest(1, id: 2), newRequest(2)]),
        Standing.loading,
      ),
      (
        'failed once and was approved since',
        film,
        newMedia(3, requests: [newRequest(2, id: 2), newRequest(4)]),
        Standing.approved,
      ),
    ]) {
      test('a title that $reason: ${standing.name}', () {
        expect(mapReport(media, title: title, is4k: false).standing, standing);
      });
    }

    test('nothing known is free, without anything', () {
      final report = mapReport(null, title: film, is4k: false);

      expect(report.standing, Standing.free);
      expect(report.download, isNull);
      expect(report.requests, isEmpty);
      expect(report.serverId, isNull);
    });

    test('requests are the ones of this quality, newest first', () {
      final media = newMedia(3, requests: [newRequest(3), newRequest(1, id: 3), newRequest(2, id: 2, is4k: true)]);

      final requests = mapReport(media, title: film, is4k: false).requests;

      expect(requests.map((request) => request.id), [3, 1]);
      expect(requests.first.askerId, 7);
      expect(requests.first.askerName, 'asker');
      expect(requests.first.title, film);
      expect(mapReport(media, title: film, is4k: true).requests.single.id, 2);
    });

    for (final (reason, entry, request, standing) in [
      ('is gone, and was asked for', 7, newRequest(1, seasons: [3]), Standing.waiting),
      ('is gone', 7, null, null),
      ('is taken for blocked by an old database', 6, null, null),
      ('was approved before anyone here knew', 3, null, Standing.approved),
      ('was approved', null, newRequest(2, seasons: [3]), Standing.approved),
      ('arrived before the rest of its request', null, newRequest(2, seasons: [3], season: 5), Standing.there),
      ('was not passed on', null, newRequest(4, seasons: [3]), Standing.failed),
      ('was declined', null, newRequest(3, seasons: [3]), null),
      ('was finished and is gone since', 1, newRequest(5, seasons: [3]), null),
    ]) {
      test('a season that $reason: ${standing?.name ?? 'free'}', () {
        final report = mapReport(
          {
            'status': 4,
            'seasons': [
              if (entry != null) {'seasonNumber': 3, 'status': entry},
            ],
            'requests': [?request],
          },
          title: series,
          is4k: false,
        );

        expect(report.seasons[3], standing);
      });
    }

    group('a download', () {
      Download? read(List<Map<String, Object?>> files) =>
          mapReport({'status': 3, 'downloadStatus': files}, title: series, is4k: false).download;

      test('of a season counts once, however many episodes it has', () {
        final download = readTitle('series-season-loading').normal.download!;

        expect(download.progress, closeTo(0.6, 0.001));
        expect(download.episodes, recordedDownloads('series-season-loading'));
        expect(download.timeLeft, const Duration(minutes: 12));
        expect(download.isStuck, isFalse);
      });

      test('of several files is as far as all of them, and takes as long as the longest', () {
        final download = read([
          {'downloadId': 'a', 'size': 100, 'sizeLeft': 0, 'timeLeft': '00:00:00', 'status': 'completed'},
          {'downloadId': 'b', 'size': 300, 'sizeLeft': 300, 'timeLeft': '1.02:30:00', 'status': 'queued'},
          {'downloadId': 'c', 'size': 0, 'sizeLeft': 0, 'timeLeft': 'soon', 'status': 'paused'},
        ])!;

        expect(download.progress, 0.25);
        expect(download.timeLeft, const Duration(days: 1, hours: 2, minutes: 30));
        expect(download.episodes, 0);
        expect(download.isStuck, isFalse);
      });

      test('of an unknown size has no progress', () {
        final download = read([
          {'downloadId': 'a', 'size': 0, 'sizeLeft': 0, 'status': 'warning'},
        ])!;

        expect(download.progress, isNull);
        expect(download.timeLeft, isNull);
        expect(download.isStuck, isTrue);
      });

      test('without a number of its own is one for each file', () {
        final download = read([
          {'size': 100, 'sizeLeft': 100},
          {'size': 100, 'sizeLeft': 0},
        ])!;

        expect(download.progress, 0.5);
      });
    });
  });

  group('mapCard', () {
    test('fills an item the way the server would', () {
      final (:item, :report) = mapPage(recordedBody('films-with-states')).cards.first;

      expect(item.isOutside, isTrue);
      expect(item.type, BaseItemKind.movie);
      expect(item.name, isNotEmpty);
      expect(item.productionYear, item.premiereDate!.year);
      expect(item.poster!.tag, isNot(contains('/')));
      expect(item.backdrop!.itemId, item.id);
      expect(item.tmdbNumber, item.outside!.number);
      expect(report.requests, isEmpty);
    });

    for (final (reason, json) in [
      ('a person', {'mediaType': 'person', 'id': 1, 'name': 'Someone'}),
      ('a collection', {'mediaType': 'collection', 'id': 1, 'title': 'Some films'}),
      ('nothing with a number', {'mediaType': 'movie', 'id': 'one'}),
      ('no object', 'movie'),
      ('null', null),
    ]) {
      test('is not made of $reason', () => expect(mapCard(json), isNull));
    }

    test('makes do with whatever is wrong', () {
      final item = mapCard({
        'mediaType': 'tv',
        'id': 5,
        'name': '',
        'originalName': 'Original',
        'firstAirDate': '',
        'posterPath': null,
        'voteAverage': 0,
        'voteCount': 0,
        'overview': 3,
      })!.item;

      expect(item.name, 'Original');
      expect(item.productionYear, isNull);
      expect(item.premiereDate, isNull);
      expect(item.poster, isNull);
      expect(item.backdrop, isNull);
      expect(item.overview, isNull);
      expect(item.communityRating, isNull);
      expect(item.childCount, isNull);
      expect(item.status, isNull);
    });

    test('is there when it is there only in 4K', () {
      final card = mapCard({
        'mediaType': 'movie',
        'id': 1,
        'mediaInfo': {'mediaType': 'movie', 'status': 1, 'status4k': 5, 'jellyfinMediaId4k': 'abc'},
      })!;

      expect(card.report.standing, Standing.there);
      expect(card.report.serverId, isNotNull);
    });

    test('takes nothing from another title with the same number', () {
      final card = mapCard({
        'mediaType': 'movie',
        'id': 1,
        'mediaInfo': {'mediaType': 'tv', 'status': 5},
      })!;

      expect(card.report.standing, Standing.free);
    });
  });

  group('a page of a list', () {
    test('goes on without an entry that makes no sense', () {
      final page = mapPage({
        'totalPages': 3,
        'results': [
          'nonsense',
          {'mediaType': 'movie'},
          {'mediaType': 'movie', 'id': 2, 'title': 'Two'},
        ],
      });

      expect(page.cards.single.item.name, 'Two');
      expect(page.pages, 3);
    });

    test('of a search leaves people out, and says what is blocked', () {
      Map<OutsideRef?, Standing> read(String name) => {
        for (final (:item, :report) in mapPage(recordedBody(name)).cards) item.outside: report.standing,
      };

      expect(read('search-person'), {(kind: OutsideKind.film, number: 1066975): Standing.free});
      // Three things with the same number.
      expect(read('search-blocked'), {
        (kind: OutsideKind.film, number: 17473): Standing.blocked,
        (kind: OutsideKind.series, number: 17473): Standing.free,
      });
    });

    test('has no more pages behind it than TMDB gives', () {
      expect(mapPage({'totalPages': 1001, 'results': const <Object?>[]}).pages, tmdbPageLimit);
      expect(mapPage(const {'results': 'nonsense'}).pages, 1);
    });
  });

  group('mapTitle', () {
    test('of a film has what our page of a film shows', () {
      final title = readTitle('film-there-4k-on-its-way');
      final item = title.item;

      expect(item.name, 'The Matrix');
      expect(item.taglines, ['Believe the unbelievable.']);
      expect(item.genres, ['Action', 'Science Fiction']);
      expect(item.studios.first.name, 'Village Roadshow Pictures');
      expect(item.runtime, const Duration(minutes: 136));
      expect(item.communityRating, closeTo(8.27, 0.01));
      expect(item.officialRating, '15');
      expect(item.premiereDay, DateTime(1999, 3, 31));
      expect(item.status, isNull);
      expect(title.collection, 2344);
      expect(title.canBeFetched, isTrue);
      expect(title.seasons, isEmpty);

      final [neo, ...] = item.castAndCrew;
      expect(neo.person.name, 'Keanu Reeves');
      expect(neo.characters, {'Neo'});
      expect(neo.item.outside, (kind: OutsideKind.person, number: 6384));
      expect(neo.item.poster!.tag, isNot(contains('/')));
      expect(item.namesOf(PersonKind.director), ['Lana Wachowski']);
    });

    test('of a series says how long it ran, who made it and how many seasons it has', () {
      final title = readTitle('series-season-loading');

      expect(title.item.years, '1975–1979');
      expect(title.item.namesOf(PersonKind.creator), ['Connie Booth']);
      expect(title.item.childCount, 2);
      expect(title.item.studios.single.name, 'BBC Two');
      expect(title.seasons.map((season) => season.name), ['Series 1', 'Series 2']);
      expect(title.seasons.first.childCount, 6);
      expect(title.seasons.first.premiereDay, DateTime(1975, 9, 19));
      expect(title.normal.serverId, isNotNull);
    });

    test('of a series that goes on has no last year', () {
      expect(readTitle('series-waiting').item.years, '2022–');
    });

    for (final (country, rating) in [('GB', '15'), ('US', 'R'), ('NZ', 'R'), (null, 'R')]) {
      test('has the age rating of $country', () {
        final title = readTitle(
          'film-there-4k-on-its-way',
          language: LanguageTag(language: 'en', country: country),
        );

        expect(title.item.officialRating, rating);
      });
    }

    test('skips ratings that say nothing', () {
      final title = mapTitle(
        const {
          'id': 1,
          'releases': {
            'results': [
              {
                'iso_3166_1': 'GB',
                'release_dates': [
                  {'certification': ''},
                  {'certification': '12A'},
                ],
              },
            ],
          },
        },
        film,
        language: _english,
        hasSpecials: false,
      )!;

      expect(title.item.officialRating, '12A');
    });

    test('offers specials only where they are taken, and last', () {
      final json = {
        'id': 1,
        'seasons': [
          {'seasonNumber': 0, 'episodeCount': 4},
          {'seasonNumber': 1, 'episodeCount': 6},
          {'seasonNumber': 2, 'episodeCount': 0},
        ],
      };
      List<int?> numbers({required bool hasSpecials}) => [
        for (final season in mapTitle(json, series, language: _english, hasSpecials: hasSpecials)!.seasons)
          season.indexNumber,
      ];

      expect(numbers(hasSpecials: false), [1]);
      expect(numbers(hasSpecials: true), [1, 0]);
    });

    test('of a series without its number at TheTVDB cannot be fetched', () {
      expect(readTitle('series-missing').canBeFetched, isTrue);
      expect(readTitle('series-bare').canBeFetched, isFalse);
    });

    test('has only trailers, as links that YouTube knows', () {
      final title = mapTitle(
        const {
          'id': 1,
          'relatedVideos': [
            {'site': 'YouTube', 'type': 'Clip', 'key': 'a'},
            {'site': 'Vimeo', 'type': 'Trailer', 'key': 'b'},
            {'site': 'YouTube', 'type': 'Trailer', 'key': 'c-1', 'name': 'First'},
            {'site': 'YouTube', 'type': 'Trailer'},
          ],
        },
        film,
        language: _english,
        hasSpecials: false,
      )!;

      expect(title.item.remoteTrailers.single.name, 'First');
      expect(title.item.youTubeTrailer?.id, 'c-1');
    });
  });

  group('what someone is known for', () {
    test('comes best known first, once each, without talk shows', () {
      final cards = mapCredits(const {
        'cast': [
          {'mediaType': 'movie', 'id': 1, 'title': 'Small', 'voteCount': 5, 'character': 'Neo'},
          {'mediaType': 'tv', 'id': 1, 'name': 'Show', 'voteCount': 900, 'character': 'Self - Guest'},
          {'mediaType': 'movie', 'id': 2, 'title': 'Big', 'voteCount': 700, 'character': 'Selfish Man'},
        ],
        'crew': [
          {'mediaType': 'movie', 'id': 2, 'title': 'Big', 'voteCount': 700, 'job': 'Producer'},
          {'mediaType': 'tv', 'id': 3, 'name': 'Directed', 'voteCount': 50, 'job': 'Director'},
        ],
      });

      expect(cards.map((card) => card.item.name), ['Big', 'Directed', 'Small']);
    });

    test('is read from what was recorded', () {
      expect(mapCredits(recordedBody('person-credits')), isNotEmpty);
    });
  });

  test('someone from a cast is filled like our own people', () {
    final person = mapCastMember(recordedBody('person'))!;

    expect(person.type, BaseItemKind.person);
    expect(person.name, 'Keanu Reeves');
    expect(person.premiereDay, DateTime(1964, 9, 2));
    expect(person.endDate, isNull);
    expect(person.productionLocations, ['Beirut, Lebanon']);
    expect(person.overview, isNotEmpty);
    expect(person.tmdbNumber, 6384);
  });

  group('a line in a list of requests', () {
    test('says what it is about and how it stands', () {
      final (:entries, :total) = mapEntries(recordedBody('requests-own'));

      expect(total, 5);
      expect(entries, hasLength(5));
      final series = entries.singleWhere((entry) => entry.request.title.kind == OutsideKind.series);
      expect(series.request.title.number, 95396);
      expect(series.request.seasons, [1]);
      expect(series.report.standing, Standing.waiting);
      expect(
        {for (final entry in entries) entry.request.title.number: entry.report.standing},
        {
          693134: Standing.waiting,
          95396: Standing.waiting,
          872585: Standing.approved,
          536869: Standing.declined,
          238: Standing.there,
        },
      );
    });

    test('knows that it failed, which the title does not say', () {
      final (:entries, total: _) = mapEntries({
        'results': [
          {
            ...newRequest(4),
            'type': 'movie',
            'media': {'tmdbId': 9, 'status': 3},
          },
          'nonsense',
          newRequest(1),
        ],
      });

      expect(entries.single.report.standing, Standing.failed);
    });

    test('knows that a season approved after the others came is not there', () {
      Standing standingAt(String approvedAt) => mapEntries({
        'results': [
          {
            ...newRequest(2),
            'type': 'tv',
            'updatedAt': approvedAt,
            'media': {'tmdbId': 9, 'status': 5, 'lastSeasonChange': '2026-12-05T10:00:00.000Z'},
            'seasons': [
              {'seasonNumber': 5, 'status': 2},
            ],
          },
        ],
      }).entries.single.standing;

      expect(standingAt('2026-12-06T10:00:00.000Z'), Standing.approved);
      expect(standingAt('2026-12-04T10:00:00.000Z'), Standing.there);
    });
  });

  group('allowances', () {
    for (final (name, films, seasons) in [('quota-none', null, null), ('quota-limited', 0, 2)]) {
      test('of $name leave $films films and $seasons seasons', () {
        final allowances = mapAllowances(recordedBody(name));

        expect(allowances.films.left, films);
        expect(allowances.seasons.left, seasons);
      });
    }

    test('of 0 are none at all', () {
      expect(
        mapAllowances(const {
          'movie': {'limit': 0, 'used': 4, 'days': 7},
        }).films.limit,
        isNull,
      );
    });
  });

  group('findObstacle', () {
    for (final (json, obstacle) in [
      (recordedBody('settings-public'), null),
      (recordedBody('settings-public-2.7.3'), null),
      (const {'initialized': false, 'mediaServerType': 4}, Refusal.notSetUp),
      (const {'initialized': true, 'mediaServerType': 4}, Refusal.notSetUp),
      (const {'initialized': true, 'mediaServerType': 1}, Refusal.otherKind),
      (const {'initialized': true}, Refusal.otherKind),
      (const {'name': 'Something'}, Refusal.notSeerr),
      (null, Refusal.notSeerr),
    ]) {
      test('finds ${obstacle?.name} in ${json?.keys.take(3)}', () => expect(findObstacle(json), obstacle));
    }
  });
}

/// How many files it says it is loading.
int recordedDownloads(String name) =>
    ((recordedBody(name)['mediaInfo']! as Map<String, Object?>)['downloadStatus']! as List<Object?>).length;
