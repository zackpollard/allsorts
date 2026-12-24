import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_line.dart';
import 'fakes.dart';

const _settings = '/DisplayPreferences/usersettings';

Map<String, Object?> newPage(List<Map<String, Object?>> items) => {'Items': items, 'TotalRecordCount': items.length};

void main() {
  const films = BaseItemDto({'Id': 'films', 'Name': 'Films', 'CollectionType': 'movies'});
  const series = BaseItemDto({'Id': 'series', 'Name': 'Series', 'CollectionType': 'tvshows'});
  const sets = BaseItemDto({'Id': 'sets', 'Name': 'Sets', 'CollectionType': 'boxsets'});
  final evening = DateTime(2026, 12, 22, 20);
  final now = DateTime.utc(2026, 12, 22, 20);

  Map<String, Object?> newPerson({Map<String, Object?> configuration = const {}, bool canWatchTv = true}) => {
    'Id': 'u1',
    'Policy': {'EnableLiveTvAccess': canWatchTv},
    'Configuration': configuration,
  };

  ({Home sut, FakeServer server, Library library, Profile profile, PersonPreferences preferences}) newContext({
    Map<String, String> sections = const {},
    Map<String, Object?> answers = const {},
    MemoryStore? store,
    DateTime Function()? clock,
    bool Function()? isKnown,
  }) {
    final server = FakeServer({
      'GET /Users/Me': newPerson(),
      'GET $_settings': {
        'CustomPrefs': {for (var i = 0; i < 10; i++) 'homesection$i': 'none', ...sections},
      },
      'GET /UserItems/Resume': newPage([
        {'Id': 'half'},
      ]),
      'GET /Shows/NextUp': newPage([
        {'Id': 'next'},
      ]),
      'GET /Items/Latest': [
        {'Id': 'new'},
      ],
      'GET /LiveTv/Programs/Recommended': newPage([
        {'Id': 'news', 'EndDate': '2026-12-22T20:30:00Z'},
      ]),
      'GET /LiveTv/Recordings': newPage([
        {'Id': 'recording'},
      ]),
      'GET /LiveTv/Timers': newPage(const []),
      ...answers,
    });
    final client = server.client();
    final logger = MemoryLogger();
    final library = Library(client: client, logger: logger);
    final profile = Profile(client: client, logger: logger);
    store ??= MemoryStore();
    final preferences = PersonPreferences(store, 'u1');
    final sut = Home(
      client: client,
      library: library,
      profile: profile,
      preferences: preferences,
      logger: logger,
      liveTv: LiveTv(
        client: client,
        userId: 'u1',
        profile: profile,
        events: ServerEvents(client: client, connector: FakeLine(), logger: logger),
        logger: logger,
        now: clock ?? () => now,
      ),
      kept: KeptViews(store: store, accountId: 'u1', isKnown: () => isKnown?.call() ?? true),
    );
    return (sut: sut, server: server, library: library, profile: profile, preferences: preferences);
  }

  List<ShelfKind> kinds(Home sut) => [...?sut.shelves.visible.value?.map((shelf) => shelf.kind)];

  test('shows the rows someone chose, from the top', () async {
    final (:sut, :server, library: _, profile: _, preferences: _) = newContext(
      sections: const {
        'homesection0': 'activerecordings',
        'homesection1': 'nextup',
        'homesection2': 'librarybuttons',
        'homesection3': 'resumeaudio',
        // The same row twice helps nobody.
        'homesection4': 'nextup',
      },
    );

    await sut.show(const [films]);
    await pumpEventQueue();

    expect(kinds(sut), [ShelfKind.recordings, ShelfKind.nextUp, ShelfKind.libraryButtons, ShelfKind.continueListening]);
    expect(server.to('/UserItems/Resume').single.uri.queryParameters['mediaTypes'], 'Audio');
    expect(server.to('/LiveTv/Recordings').single.uri.queryParameters['isInProgress'], 'true');
  });

  test('has the recording of a film that was recorded before, which the server leaves out', () async {
    final context = newContext(
      sections: const {'homesection0': 'activerecordings'},
      answers: {
        'GET /LiveTv/Recordings': newPage(const []),
        'GET /LiveTv/Timers': newPage(const [
          {'Id': 't1', 'Name': 'The Ferry', 'Status': 'InProgress'},
        ]),
        'GET /Items': newPage(const [
          {
            'Id': 'first',
            'MediaSources': [
              {'Id': 'second'},
            ],
          },
        ]),
        'GET /Items/second': {'Id': 'second', 'TimerId': 't1'},
      },
    );

    await context.sut.show(const [films]);
    await pumpEventQueue();

    expect(context.sut.shelves.visible.value!.single.items.value!.map((item) => item.id), ['second']);
  });

  test('starts with what someone was watching when they never chose', () async {
    final context = newContext(
      answers: const {
        'GET $_settings': <String, Object?>{'CustomPrefs': <String, Object?>{}},
      },
    );

    await context.sut.show(const [films]);
    await pumpEventQueue();

    expect(kinds(context.sut), [
      ShelfKind.continueWatching,
      ShelfKind.continueListening,
      ShelfKind.continueReading,
      ShelfKind.onNow,
      ShelfKind.nextUp,
      ShelfKind.latest,
    ]);
  });

  test('has what is new in each library, apart from those that only collect and those left out', () async {
    final context = newContext(
      sections: const {'homesection0': 'latestmedia'},
      answers: {
        'GET /Users/Me': newPerson(
          configuration: const {
            'LatestItemsExcludes': ['ser-ies'],
          },
        ),
      },
    );

    await context.sut.show(const [films, series, sets]);
    await pumpEventQueue();

    expect(context.server.to('/Items/Latest').map((request) => request.uri.queryParameters['parentId']), ['films']);
  });

  test('has no television for someone who may not watch it', () async {
    final context = newContext(
      sections: const {'homesection0': 'livetv', 'homesection1': 'nextup'},
      answers: {'GET /Users/Me': newPerson(canWatchTv: false)},
    );

    await context.sut.show(const [films]);
    await pumpEventQueue();

    expect(kinds(context.sut), [ShelfKind.nextUp]);
    expect(context.server.to('/LiveTv/Programs/Recommended'), isEmpty);
  });

  test('asks for next episodes as someone wants them, and again when that changes', () async {
    final context = newContext(sections: const {'homesection0': 'nextup'});
    await context.sut.show(const [films]);
    await pumpEventQueue();

    context.preferences.nextUpDays.value = 0;
    context.preferences.isRewatching.value = true;
    await pumpEventQueue();

    final asked = context.server.to('/Shows/NextUp').map((request) => request.uri.queryParameters).toList();
    expect(asked.first['nextUpDateCutoff'], startsWith('2025-12-22'));
    expect(asked.first['enableRewatching'], 'false');
    expect(asked.last, isNot(contains('nextUpDateCutoff')));
    expect(asked.last['enableRewatching'], 'true');
  });

  group('with Continue watching and Next up in one row', () {
    const last = {
      'Id': 'e1',
      'Type': 'Episode',
      'SeriesId': 's1',
      'UserData': {'LastPlayedDate': '2026-12-21T20:00:00Z'},
    };
    final answers = {
      'GET /UserItems/Resume': newPage([
        {
          'Id': 'half',
          'Type': 'Movie',
          'UserData': {'LastPlayedDate': '2026-12-20T20:00:00Z'},
        },
      ]),
      'GET /Shows/NextUp': newPage([
        {'Id': 'e2', 'Type': 'Episode', 'SeriesId': 's1'},
      ]),
      'GET /Items': newPage([last]),
    };
    List<String?>? idsIn(Home sut) => sut.shelves.visible.value?.first.items.value?.map((item) => item.id).toList();

    test('puts it in the place of the first of them, newest first', () async {
      final context = newContext(
        sections: const {'homesection0': 'nextup', 'homesection1': 'resumeaudio', 'homesection2': 'resume'},
        answers: answers,
      );
      context.preferences.isNextUpMerged.value = true;

      await context.sut.show(const [films]);
      await pumpEventQueue();

      expect(kinds(context.sut), [ShelfKind.keepWatching, ShelfKind.continueListening]);
      expect(idsIn(context.sut), ['e2', 'half']);
      final asked = context.server.to('/Items').single.uri.queryParameters;
      expect((asked['includeItemTypes'], asked['filters'], asked['sortBy']), ('Episode', 'IsPlayed', 'DatePlayed'));
    });

    test('keeps to how long ago a series may have been watched', () async {
      final context = newContext(sections: const {'homesection0': 'nextup'}, answers: answers);
      context.preferences.isNextUpMerged.value = true;
      await context.sut.show(const [films]);
      await pumpEventQueue();

      context.preferences.nextUpDays.value = 30;
      await pumpEventQueue();

      final asked = context.server.to('/Shows/NextUp').map((request) => request.uri.queryParameters).toList();
      expect(asked.first['nextUpDateCutoff'], startsWith('2025-12-22'));
      expect(asked.last['nextUpDateCutoff'], startsWith('2026-11-22'));
    });

    test('goes back to two rows, without a change for the official apps', () async {
      final context = newContext(
        sections: const {'homesection0': 'resume', 'homesection1': 'nextup'},
        answers: answers,
      );
      context.preferences.isNextUpMerged.value = true;
      await context.sut.show(const [films]);
      await pumpEventQueue();

      context.preferences.isNextUpMerged.value = false;
      await pumpEventQueue();

      expect(kinds(context.sut), [ShelfKind.continueWatching, ShelfKind.nextUp]);
      expect(context.server.requests.where((request) => request.method == 'POST'), isEmpty);
    });
  });

  group('with something pinned', () {
    const christmas = BaseItemDto({'Id': 'set', 'Name': 'Christmas', 'Type': 'BoxSet'});
    const party = BaseItemDto({'Id': 'list', 'Name': 'Party', 'Type': 'Playlist'});
    const drama = BaseItemDto({'Id': 'drama', 'Name': 'Drama', 'Type': 'Genre'});
    final answers = {
      for (final item in [christmas, party, drama]) 'GET /Items/${item.id}': item.json,
      'GET /Items': newPage([
        {'Id': 'inside'},
      ]),
      'GET /Playlists/list/Items': newPage([
        {'Id': 'song', 'Type': 'Audio'},
      ]),
    };

    test('shows it where it was put, with the names of the rows', () async {
      final context = newContext(
        sections: const {'homesection0': 'nextup', 'homesection4': 'resume'},
        answers: answers,
      );
      context.sut.rows
        ..pin(christmas)
        ..pin(party)
        ..move(context.sut.rows.all.whereType<PinnedRow>().last, under: const HomeSlot(0));

      await context.sut.show(const [films]);
      await pumpEventQueue();

      expect(kinds(context.sut), [ShelfKind.nextUp, ShelfKind.pinned, ShelfKind.continueWatching, ShelfKind.pinned]);
      final shelves = context.sut.shelves.visible.value!;
      expect((shelves[1].name, shelves[1].items.value!.single.id), ('Party', 'song'));
      expect((shelves[3].name, shelves[3].items.value!.single.id), ('Christmas', 'inside'));
      final asked = context.server.to('/Items').single.uri.queryParameters;
      // The order of the collection itself.
      expect((asked['parentId'], asked.containsKey('sortBy')), ('set', false));
    });

    test('picks from a genre at random, and keeps the pick when something in it changes', () async {
      final context = newContext(answers: answers);
      context.sut.rows.pin(drama);
      await context.sut.show(const [films]);
      await pumpEventQueue();

      context.library.markChanged(const LibraryChange.marked({'inside'}));
      await pumpEventQueue();

      final asked = context.server.to('/Items').map((request) => request.uri.queryParameters).toList();
      expect((asked.first['genreIds'], asked.first['sortBy']), ('drama', 'Random'));
      expect(asked.last['ids'], 'inside');
    });

    test('drops what was deleted, instead of showing everything', () async {
      final context = newContext(
        sections: const {'homesection0': 'nextup'},
        answers: {...answers, 'GET /Items/set': 404},
      );
      context.sut.rows.pin(christmas);

      await context.sut.show(const [films]);
      await pumpEventQueue();

      expect(kinds(context.sut), [ShelfKind.nextUp]);
      expect(context.server.to('/Items'), isEmpty);
      expect(context.sut.rows.has(christmas), isFalse);
    });

    test('keeps what the server only fails to give', () async {
      final context = newContext(answers: {...answers, 'GET /Items/set': 500});
      context.sut.rows.pin(christmas);

      await context.sut.show(const [films]);
      await pumpEventQueue();

      expect(context.sut.rows.has(christmas), isTrue);
    });

    test('takes the new name of a collection', () async {
      final context = newContext(
        answers: {
          ...answers,
          'GET /Items/set': {...christmas.json, 'Name': 'New Year'},
        },
      );
      context.sut.rows.pin(christmas);

      await context.sut.show(const [films]);
      await pumpEventQueue();

      expect(context.sut.shelves.visible.value!.single.name, 'New Year');
    });
  });

  group('with suggestions', () {
    const sections = {'homesection0': 'nextup'};
    final answers = {
      'GET /UserViews': newPage([films.json]),
      'GET /Movies/Recommendations': [
        {
          'BaselineItemName': 'Glass Forest',
          'Items': [
            for (final id in ['a', 'b', 'c']) {'Id': id},
          ],
        },
      ],
      'GET /Items': (ApiRequest request) => newPage([
        for (final id in request.uri.queryParametersAll['ids'] ?? const <String>[]) {'Id': id},
      ]),
    };

    test('shows them below all others, once those are there', () async {
      final nextUp = Completer<Object?>();
      final context = newContext(sections: sections, answers: {...answers, 'GET /Shows/NextUp': nextUp});
      context.preferences.hasSuggestions.value = true;

      await context.sut.show(const [films]);
      await pumpEventQueue();
      expect(context.server.to('/Movies/Recommendations'), isEmpty);

      nextUp.complete(
        newPage([
          {'Id': 'next'},
        ]),
      );
      await pumpEventQueue();

      expect(kinds(context.sut), [ShelfKind.nextUp, ShelfKind.becauseWatched]);
      final row = context.sut.shelves.visible.value!.last;
      expect(row.name, 'Glass Forest');
      expect(row.items.value!.map((item) => item.id), ['a', 'b', 'c']);
      expect(context.server.to('/Shows/NextUp'), hasLength(1));
    });

    test('has none until someone wants them, and none when they no longer do', () async {
      final context = newContext(sections: sections, answers: answers);
      await context.sut.show(const [films]);
      await pumpEventQueue();
      expect(context.server.to('/Movies/Recommendations'), isEmpty);

      context.preferences.hasSuggestions.value = true;
      await pumpEventQueue();
      expect(kinds(context.sut), [ShelfKind.nextUp, ShelfKind.becauseWatched]);

      context.preferences.hasSuggestions.value = false;
      await pumpEventQueue();
      expect(kinds(context.sut), [ShelfKind.nextUp]);
    });

    test('keeps them for the day, also when the app starts again', () async {
      final store = MemoryStore();
      var time = evening;
      for (final (start, asked) in [(evening, 1), (DateTime(2026, 12, 23, 1), 0), (DateTime(2026, 12, 23, 9), 1)]) {
        time = start;
        final context = newContext(sections: sections, answers: answers, store: store, clock: () => time);
        context.preferences.hasSuggestions.value = true;

        await context.sut.show(const [films]);
        await pumpEventQueue();
        context.sut.renew();
        await pumpEventQueue();

        expect(kinds(context.sut), [ShelfKind.nextUp, ShelfKind.becauseWatched]);
        expect(context.server.to('/Movies/Recommendations'), hasLength(asked), reason: '$start');
      }
    });

    test('has others the next day, and for other libraries', () async {
      var time = evening;
      final context = newContext(sections: sections, answers: answers, clock: () => time);
      context.preferences.hasSuggestions.value = true;
      await context.sut.show(const [films]);
      await pumpEventQueue();
      final first = context.sut.shelves.visible.value!.last;

      time = evening.add(const Duration(days: 1));
      context.sut.renew();
      await pumpEventQueue();
      expect(context.sut.shelves.visible.value!.last, isNot(same(first)));
      expect(context.server.to('/Movies/Recommendations'), hasLength(2));

      context.server.answers['GET /UserViews'] = newPage([sets.json]);
      await context.sut.show(const [sets]);
      await pumpEventQueue();
      expect(kinds(context.sut), [ShelfKind.nextUp]);
    });

    test('leaves out libraries that are hidden', () async {
      final person = newPerson(
        configuration: const {
          'MyMediaExcludes': ['fi-lms'],
        },
      );
      final context = newContext(sections: sections, answers: {...answers, 'GET /Users/Me': person});
      context.preferences.hasSuggestions.value = true;

      await context.sut.show(const [series]);
      await pumpEventQueue();

      expect(kinds(context.sut), [ShelfKind.nextUp]);
      expect(context.server.to('/Movies/Recommendations'), isEmpty);
    });

    for (final (what, answer, isAskedAgain) in [
      ('tries again when the server was not there', const ServerUnreachable(''), true),
      ('does without when the server has none to give', 500, false),
    ]) {
      test(what, () async {
        final context = newContext(sections: sections, answers: {...answers, 'GET /Movies/Recommendations': answer});
        context.preferences.hasSuggestions.value = true;
        await context.sut.show(const [films]);
        await pumpEventQueue();
        expect(kinds(context.sut), [ShelfKind.nextUp]);

        context.sut.renew();
        await pumpEventQueue();

        expect(context.server.to('/Movies/Recommendations'), hasLength(isAskedAgain ? 2 : 1));
      });
    }

    test('looks again the next time the app starts when there was nothing to base any on', () async {
      final store = MemoryStore();
      for (final _ in [1, 2]) {
        final context = newContext(
          sections: sections,
          answers: {...answers, 'GET /Movies/Recommendations': const <Object>[]},
          store: store,
        );
        context.preferences.hasSuggestions.value = true;

        await context.sut.show(const [films]);
        await pumpEventQueue();

        expect(context.server.to('/Movies/Recommendations'), hasLength(1));
      }
    });
  });

  group('the libraries', () {
    const sections = {'homesection0': 'latestmedia'};
    final both = {
      'GET /UserViews': newPage([films.json, series.json]),
    };
    final kept = MemoryStore({'u1/libraries': '[{"Id": "gone", "Name": "Gone", "CollectionType": "movies"}]'});
    List<String?> asked(FakeServer server) => [
      for (final request in server.to('/Items/Latest')) request.uri.queryParameters['parentId'],
    ];

    test('from last time are there at once, but only those the server names get rows', () async {
      final held = Completer<Object?>();
      final context = newContext(sections: sections, store: kept, answers: {'GET /UserViews': held});
      final loaded = context.sut.loadViews();
      context.sut.renew();
      await pumpEventQueue();
      expect(context.sut.keptViews!.single.name, 'Gone');
      expect(asked(context.server), isEmpty);
      expect(context.sut.shelves.visible.value, isNull);

      held.complete(both['GET /UserViews']);
      expect((await loaded).map((view) => view.id), ['films', 'series']);
      await pumpEventQueue();

      expect(asked(context.server), ['films', 'series']);
      expect(context.sut.keptViews!.map((view) => view.id), ['films', 'series']);
    });

    test('of a late answer never take the place of newer ones', () async {
      final (first, second) = (Completer<Object?>(), Completer<Object?>());
      final context = newContext(
        sections: sections,
        answers: {
          'GET /UserViews': Sequence([first, second]),
        },
      );
      unawaited(context.sut.loadViews());
      unawaited(context.sut.loadViews());

      second.complete(newPage([series.json]));
      await pumpEventQueue();
      first.complete(newPage([films.json]));
      await pumpEventQueue();

      expect(asked(context.server), ['series']);
      expect(context.sut.keptViews!.single.id, 'series');
    });
  });

  group('the library with a place of its own', () {
    const tv = BaseItemDto({'Id': 'tv', 'Name': 'Live TV', 'CollectionType': 'livetv'});
    const music = BaseItemDto({'Id': 'music', 'Name': 'Music', 'CollectionType': 'music'});

    for (final (reason, views, expected) in [
      ('is what is on TV', [films, music, tv], tv),
      ('is music without TV', [films, series, music], music),
      ('is the first one without either', [series, films], series),
      ('is none where there are none', <BaseItemDto>[], null),
    ]) {
      test(reason, () => expect(newContext().sut.thirdPlaceIn(views), expected));
    }

    test('is the one that was chosen, for as long as it is there', () {
      final ctx = newContext();

      ctx.preferences.thirdPlace.value = 'films';

      expect(ctx.sut.thirdPlaceIn(const [tv, series, films]), films);
      expect(ctx.sut.thirdPlaceIn(const [tv, series]), tv);
      expect(ctx.sut.thirdPlaceIn(const [tv, series, films]), films);
    });
  });

  test('has the rows of someone the server could not tell about at first', () async {
    final context = newContext(
      sections: const {'homesection0': 'livetv'},
      answers: {'GET /Users/Me': const ServerUnreachable('')},
    );
    await context.sut.show(const [films]);
    expect(kinds(context.sut), isEmpty);

    context.server.answers['GET /Users/Me'] = newPerson();
    await context.profile.reload();
    await pumpEventQueue();

    expect(kinds(context.sut), [ShelfKind.onNow]);
  });

  test('loads only the rows that a change is about', () async {
    final context = newContext(sections: const {'homesection0': 'nextup', 'homesection1': 'latestmedia'});
    await context.sut.show(const [films, series]);
    await pumpEventQueue();
    context.server.requests.clear();

    context.library.markChanged(const LibraryChange.content({'series'}));
    await pumpEventQueue();

    expect(context.server.to('/Items/Latest').map((request) => request.uri.queryParameters['parentId']), ['series']);
    expect(context.sut.viewsRevision.value, 1);
  });

  test('marks do not ask for the libraries again', () async {
    final context = newContext();

    context.library.markChanged(const LibraryChange.marked({'other'}));

    expect(context.sut.viewsRevision.value, 0);
  });

  test('changes its rows when another one is chosen, and keeps the others', () async {
    final context = newContext(
      sections: const {'homesection0': 'nextup', 'homesection1': 'resume'},
      answers: const {'POST $_settings': 204},
    );
    await context.sut.show(const [films]);
    await pumpEventQueue();
    final nextUp = context.sut.shelves.visible.value!.first;

    context.sut.slots[1].value = HomeSection.latest.stored;
    await pumpEventQueue();

    expect(kinds(context.sut), [ShelfKind.nextUp, ShelfKind.latest]);
    expect(context.sut.shelves.visible.value!.first, same(nextUp));
    expect(context.server.to('/Shows/NextUp'), hasLength(1));
  });

  test('lets two rows change places', () async {
    final context = newContext(sections: const {'homesection0': 'resume', 'homesection1': 'nextup'});
    context.server.answers['POST $_settings'] = () {
      context.server.answers['GET $_settings'] = context.server.requests.last.body;
    };
    await context.sut.show(const [films]);

    context.sut.place(0, HomeSection.nextUp);
    context.sut.place(2, HomeSection.none);
    await pumpEventQueue();

    expect(context.sut.slots.take(3).map((slot) => slot.value), ['nextup', 'resume', 'none']);
    expect(kinds(context.sut), [ShelfKind.nextUp, ShelfKind.continueWatching]);
  });

  test('looks at the libraries again once the server knows about another order', () async {
    final context = newContext(
      sections: const {'homesection0': 'latestmedia'},
      answers: {
        'POST /Users/Configuration': 204,
        'GET /Users/Me': newPerson(configuration: const {'HidePlayedInLatest': false}),
      },
    );
    await context.sut.show(const [films]);
    await pumpEventQueue();

    context.profile.configured('HidePlayedInLatest', initial: true).value = true;
    await pumpEventQueue();

    expect(context.sut.viewsRevision.value, 1);
    expect(context.server.to('/Items/Latest'), hasLength(2));
  });

  for (final (reason, end, isAsked) in [
    ('when one is over', '2026-12-22T19:59:00Z', true),
    ('not while all go on', '2026-12-22T20:30:00Z', false),
  ]) {
    test('asks what is on again $reason', () async {
      final context = newContext(
        sections: const {'homesection0': 'livetv'},
        answers: {
          'GET /LiveTv/Programs/Recommended': newPage([
            {'Id': 'news', 'EndDate': end},
          ]),
        },
      );
      await context.sut.show(const [films]);
      await pumpEventQueue();

      context.sut.renew();
      await pumpEventQueue();

      expect(context.server.to('/LiveTv/Programs/Recommended'), hasLength(isAsked ? 2 : 1));
    });
  }
}
