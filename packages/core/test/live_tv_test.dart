import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'live_tv_context.dart';

void main() {
  group('recording', () {
    const defaults = {'Type': 'SeriesTimer', 'ProgramId': 'p1', 'ExternalProgramId': 'x', 'PrePaddingSeconds': 60};

    for (final (name, start, path) in [
      ('one showing', (LiveTv sut) => sut.record('p1'), '/LiveTv/Timers'),
      ('a series', (LiveTv sut) => sut.recordSeries('p1'), '/LiveTv/SeriesTimers'),
    ]) {
      test('$name sends back everything the server proposed', () async {
        final ctx = LiveTvContext(answers: {'GET /LiveTv/Timers/Defaults': defaults, 'POST $path': 204});

        await start(ctx.liveTv);

        expect(ctx.bodies(path).single, defaults);
        expect(ctx.liveTv.revision.value, 1);
      });
    }

    for (final (name, policy, expected) in [
      ('nobody until the server says so', null, false),
      ('those who are allowed to', {'EnableLiveTvManagement': true}, true),
      ('no one else', {'EnableLiveTvManagement': false}, false),
      ('administrators whatever else is said', {'EnableLiveTvManagement': false, 'IsAdministrator': true}, true),
    ]) {
      test('is for $name', () async {
        final ctx = LiveTvContext(
          answers: {
            'GET /Users/Me': {'Id': 'u1', 'Policy': policy},
          },
        );

        await ctx.profile.load();

        expect(ctx.liveTv.canRecord, expected);
      });
    }

    test('looks again when the server refuses, because something was not as it seemed', () async {
      final ctx = LiveTvContext(answers: {'DELETE /LiveTv/Timers/t1': 404});

      await expectLater(ctx.liveTv.cancelTimer('t1'), throwsA(isA<RequestRejected>()));

      expect(ctx.liveTv.revision.value, 1);
    });
  });

  group('messages about recordings', () {
    test('make lists reload once after a burst', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = LiveTvContext();
        ctx.liveTv;
        ctx.events.open();
        await timers.elapse(timerQuiet);
        final before = ctx.liveTv.revision.value;

        for (var i = 0; i < 200; i++) {
          ctx.line.emit(SessionMessageType.timerCreated);
        }
        await timers.elapse(timerQuiet ~/ 2);
        ctx.line.emit(SessionMessageType.seriesTimerCreated);
        await pumpEventQueue();
        await timers.elapse(timerQuiet ~/ 2);
        expect(ctx.liveTv.revision.value, before);
        await timers.elapse(timerQuiet);

        expect(ctx.liveTv.revision.value, before + 1);
        await ctx.events.close();
      });
    });

    test('are caught up with after the line was down', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = LiveTvContext();
        final before = ctx.liveTv.revision.value;

        ctx.events.open();
        await timers.elapse(timerQuiet);

        expect(ctx.liveTv.revision.value, before + 1);
        await ctx.events.close();
      });
    });
  });

  group('the clock', () {
    for (final (name, server, expected) in [
      ('follows the server when it is far off', DateTime.utc(2026, 5, 1, 13), DateTime.utc(2026, 5, 1, 13)),
      ('is left alone when it is nearly right', DateTime.utc(2026, 5, 1, 12, 10, 20), DateTime.utc(2026, 5, 1, 12, 10)),
    ]) {
      test(name, () async {
        final ctx = LiveTvContext(
          answers: {
            'GET /LiveTv/GuideInfo': {
              'StartDate': server.toIso8601String(),
              'EndDate': server.add(const Duration(days: 7)).toIso8601String(),
            },
          },
        );

        final end = await ctx.liveTv.getGuideEnd();

        expect(ctx.liveTv.now(), expected);
        expect(end, server.add(const Duration(days: 7)));
      });
    }

    LiveTvContext anHourBehind() => LiveTvContext(
      answers: {
        'GET /LiveTv/GuideInfo': {'StartDate': '2026-05-01T13:10:00Z'},
      },
    );

    test('is set once the server can be heard, before anyone opens the guide', () async {
      final ctx = anHourBehind();
      expect(ctx.liveTv.now(), ctx.now);

      ctx.events.open();
      await pumpEventQueue();

      expect(ctx.liveTv.now(), DateTime.utc(2026, 5, 1, 13, 10));
      await ctx.events.close();
    });

    test('is set at once when the server was heard before', () async {
      final ctx = anHourBehind();
      ctx.events.open();
      await pumpEventQueue();

      ctx.liveTv;
      await pumpEventQueue();

      expect(ctx.liveTv.now(), DateTime.utc(2026, 5, 1, 13, 10));
      await ctx.events.close();
    });

    for (final (name, passed, expected) in [
      ('goes on from there', const Duration(minutes: 5), DateTime.utc(2026, 5, 1, 13, 15)),
      ('is trusted again once the device puts it right', Duration.zero, DateTime.utc(2026, 5, 1, 13, 15)),
    ]) {
      test(name, () async {
        final ctx = anHourBehind();
        await ctx.liveTv.getGuideEnd();

        ctx
          ..elapsed = passed
          ..now = passed == Duration.zero ? DateTime.utc(2026, 5, 1, 13, 15) : ctx.now.add(passed);

        expect(ctx.liveTv.now(), expected);
      });
    }

    test('is not asked for by someone who may not watch channels', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /Users/Me': {
            'Id': 'u1',
            'Policy': {'EnableLiveTvAccess': false},
          },
        },
      );
      await ctx.profile.load();

      ctx.liveTv;
      ctx.events.open();
      await pumpEventQueue();

      expect(ctx.events.isConnected.value, isTrue);
      expect(ctx.server.to('/LiveTv/GuideInfo'), isEmpty);
      await ctx.events.close();
    });
  });

  group('lists', () {
    test('of what is on now have one page, because the server repeats the first one', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /LiveTv/Programs/Recommended': {
            'Items': [
              for (var i = 0; i < 70; i++) newProgramme('$i', start: DateTime.utc(2026), end: DateTime.utc(2027)),
            ],
          },
        },
      );
      final sut = ctx.liveTv.listProgrammes(const ProgrammeQuery(shelf: ProgrammeShelf.onNow));

      await sut.ensure(0);
      await sut.ensure(69);

      expect((sut.total, sut[69]!.id), (70, '69'));
      expect(ctx.server.requests, hasLength(1));
    });

    test('of a shelf look no further than a day, or the server takes seconds', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /LiveTv/Programs': {'Items': <Object>[]},
        },
      );

      await ctx.liveTv.getShelf(ProgrammeShelf.movies);

      final query = ctx.server.requests.single.uri.queryParameters;
      expect(DateTime.parse(query['maxStartDate']!), ctx.now.add(shelfReach));
      expect((query['isMovie'], query.containsKey('isSeries')), ('true', false));
    });

    test('of channels follow the settings shared with the official apps', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed'},
          'GET /DisplayPreferences/usersettings': {
            'CustomPrefs': {'livetv-channelorder': 'DatePlayed', 'livetv-favoritechannelsattop': 'false'},
          },
        },
      );
      await ctx.profile.load();

      await ctx.liveTv.listChannels(filter: ChannelFilter.sports).ensure(0);

      final query = ctx.server.requests.last.uri.queryParameters;
      expect(query, containsPair('sortBy', 'DatePlayed'));
      expect(query, containsPair('sortOrder', 'Descending'));
      expect(query, containsPair('enableFavoriteSorting', 'false'));
      expect(query, containsPair('isSports', 'true'));
      expect(query.keys, isNot(contains('isNews')));
    });

    test('of a channel start with what is on now, also when the guide has more', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /LiveTv/Programs': {
            'Items': [newProgramme('p1', start: DateTime.utc(2026), end: DateTime.utc(2027))],
            'TotalRecordCount': 700,
          },
        },
      );
      final sut = ctx.liveTv.listComing('c1');

      await sut.ensure(0);

      final query = ctx.server.to('/LiveTv/Programs').single.uri.queryParameters;
      expect((query['channelIds'], query['hasAired'], query['sortBy']), ('c1', 'false', 'StartDate'));
      expect(DateTime.parse(query['maxStartDate']!), ctx.now.add(programmeListReach));
      expect((sut[0]!.id, sut.total), ('p1', 700));
    });

    for (final (name, timerId, expected) in [('that is running', 't1', 'r1'), ('that has just ended', 't9', null)]) {
      test('of recordings have the one of a programme $name', () async {
        final ctx = LiveTvContext(
          answers: {
            'GET /LiveTv/Recordings': {
              'Items': [
                {'Id': 'r0', 'TimerId': 't0', 'Type': 'Recording'},
                {'Id': 'r1', 'TimerId': 't1', 'Type': 'Recording'},
              ],
            },
          },
        );
        final programme = Programme.of(
          BaseItemDto(
            newProgramme('p1', start: DateTime.utc(2026), end: DateTime.utc(2027), extra: {'TimerId': timerId}),
          ),
        )!;

        expect((await ctx.liveTv.findRunningRecording(programme))?.id, expected);
      });
    }

    test('of running recordings have one that the server hides, because the same was recorded before', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /LiveTv/Recordings': {'Items': <Object>[]},
          'GET /LiveTv/Timers': {
            'Items': [
              {'Id': 't1', 'Name': 'The Ferry', 'Status': 'InProgress'},
              {'Id': 't2', 'Name': 'The News', 'Status': 'New'},
            ],
          },
          'GET /Items': {
            'Items': [
              {
                'Id': 'r1',
                'Type': 'Movie',
                'MediaSources': [
                  {'Id': 'r1', 'RunTimeTicks': 6000000000},
                  {'Id': 'r2'},
                ],
              },
            ],
          },
          'GET /Items/r2': {
            'Id': 'r2',
            'Name': 'The Ferry (1961) - 1',
            'Type': 'Recording',
            'Status': 'InProgress',
            'TimerId': 't1',
          },
        },
      );

      final running = await ctx.liveTv.getRunningRecordings();

      expect(running.map((recording) => (recording.id, recording.name)), [('r2', 'The Ferry')]);
      expect(ctx.server.to('/Items').single.uri.queryParameters, containsPair('searchTerm', 'The Ferry'));
    });

    test('of finished recordings leave out those that are still being made', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /LiveTv/Recordings': {
            'Items': [
              {'Id': 'r0', 'Type': 'Recording', 'Status': 'InProgress'},
              for (var i = 1; i <= 25; i++) {'Id': 'r$i', 'Type': 'Movie'},
            ],
          },
          'GET /LiveTv/Recordings/Folders': {'Items': <Object>[]},
        },
      );

      final shelf = ctx.liveTv.getRecordingShelves().firstWhere((shelf) => shelf.kind == ShelfKind.recorded);
      await shelf.load();

      expect(shelf.items.value!.first.id, 'r1');
      expect((shelf.items.value!.length, shelf.hasMore), (20, true));
    });

    test('of programmes come as one row each', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /LiveTv/Programs/Recommended': <String, Object>{'Items': <Object>[]},
        },
      );

      final shelves = ctx.liveTv.getProgrammeShelves();
      await shelves.first.load();

      expect(shelves.map((shelf) => shelf.programmes), ProgrammeShelf.values);
      expect(ctx.server.to('/LiveTv/Programs/Recommended'), hasLength(1));
    });

    test('of what is planned come soonest first and leave out what was called off', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /LiveTv/Timers': {
            'Items': [
              {'Id': 'late', 'StartDate': '2026-05-02T10:00:00Z'},
              {'Id': 'soon', 'StartDate': '2026-05-01T10:00:00Z'},
            ],
          },
        },
      );

      final schedule = await ctx.liveTv.getSchedule();

      expect(schedule.map((timer) => timer.id), ['soon', 'late']);
      expect(ctx.server.requests.single.uri.queryParameters, {'isActive': 'false', 'isScheduled': 'true'});
    });
  });

  group('GuideSettings', () {
    test('writes what the official apps can read', () async {
      final ctx = LiveTvContext(
        answers: {
          'GET /DisplayPreferences/usersettings': {'CustomPrefs': <String, Object?>{}},
          'POST /DisplayPreferences/usersettings': 204,
        },
      );
      final sut = ctx.liveTv.settings;
      expect((sut.isNewShown.value, sut.isRepeatShown.value), (true, false));

      sut.isNewShown.value = false;
      sut.order.value = ChannelOrder.recent;
      await pumpEventQueue();

      expect(ctx.bodies('/DisplayPreferences/usersettings').last['CustomPrefs'], {'livetv-channelorder': 'DatePlayed'});
    });
  });

  test('live TV opens on the guide until someone chooses another part', () async {
    final ctx = LiveTvContext(
      answers: {
        'GET /DisplayPreferences/usersettings': {
          'CustomPrefs': {'landing-livetv': 'seriestimers'},
        },
      },
    );
    final landing = ctx.liveTv.settings.landing;
    expect(landing.value, LiveTvTab.guide);

    await ctx.profile.load();

    expect(landing.value, LiveTvTab.series);
  });

  group('recordingActions', () {
    final start = DateTime.utc(2026, 5, 1, 12);
    Programme programme({bool isSeries = true, String? timer, String? rule, bool isRecording = false}) => Programme(
      id: 'p',
      channelId: 'c',
      name: 'p',
      start: start,
      end: start.add(const Duration(hours: 1)),
      isSeries: isSeries,
      timerId: timer,
      seriesTimerId: rule,
      isRecording: isRecording,
    );

    for (final (name, item, isOn, expected) in [
      ('a film', programme(isSeries: false), false, [RecordingAction.record]),
      ('an episode', programme(), false, [RecordingAction.record, RecordingAction.recordSeries]),
      (
        'a planned episode',
        programme(timer: 't'),
        false,
        [RecordingAction.cancel, RecordingAction.options, RecordingAction.recordSeries],
      ),
      (
        'a planned film that has begun, whatever the server said before',
        programme(isSeries: false, timer: 't'),
        true,
        [RecordingAction.stop],
      ),
      (
        'a film being recorded',
        programme(isSeries: false, timer: 't', isRecording: true),
        false,
        [RecordingAction.stop],
      ),
      (
        'an episode of a recorded series',
        programme(timer: 't', rule: 's'),
        false,
        [RecordingAction.cancel, RecordingAction.options, RecordingAction.seriesOptions, RecordingAction.cancelSeries],
      ),
      (
        'an episode that its rule leaves out',
        programme(rule: 's'),
        false,
        [RecordingAction.record, RecordingAction.seriesOptions, RecordingAction.cancelSeries],
      ),
    ]) {
      test('for $name', () {
        final now = isOn ? start : start.subtract(const Duration(minutes: 1));

        expect(recordingActions(item, now: now, canRecord: true), expected);
        expect(recordingActions(item, now: now, canRecord: false), isEmpty);
      });
    }

    for (final (name, item, expected) in [
      ('there is nothing to do', programme(), <RecordingAction>[]),
      ('its recording can run on for a while', programme(timer: 't', isRecording: true), [RecordingAction.stop]),
    ]) {
      test('once an episode is over, $name', () {
        expect(recordingActions(item, now: item.end, canRecord: true), expected);
      });
    }
  });

  group('Programme', () {
    final start = DateTime.utc(2026, 5, 1, 12);
    final end = DateTime.utc(2026, 5, 1, 13);

    test('leaves out entries without usable times', () {
      expect(Programme.of(BaseItemDto(newProgramme('p', start: start, end: start))), isNull);
      expect(Programme.of(const BaseItemDto({'Id': 'p', 'StartDate': '2026-05-01T12:00:00Z'})), isNull);
    });

    test('belongs to the first kind that fits', () {
      final item = newProgramme('p', start: start, end: end, extra: {'IsNews': true, 'IsSports': true});

      expect(Programme.of(BaseItemDto(item))!.kind, ProgrammeKind.sports);
    });

    test('of a timer takes the times of the timer and the rest from the guide', () {
      final sut = Programme.ofTimer(
        TimerInfoDto({
          'Id': 't1',
          'ProgramId': 'p',
          'ChannelName': 'One',
          'ChannelId': 'c1',
          'ChannelPrimaryImageTag': 'logo',
          'StartDate': start.toIso8601String(),
          'EndDate': end.toIso8601String(),
          'Status': 'InProgress',
          'ProgramInfo': {'Id': 'p', 'Name': 'News', 'IsNews': true, 'EpisodeTitle': 'Late', 'IndexNumber': 3},
        }),
      )!;

      expect((sut.id, sut.timerId, sut.name, sut.channelName), ('p', 't1', 'News', 'One'));
      expect((sut.start, sut.isRecording, sut.kind, sut.episodeTitle), (start, true, ProgrammeKind.news, 'Late'));
      expect((sut.channelLogo!.itemId, sut.channelLogo!.tag, sut.episodeCode), ('c1', 'logo', 'E3'));
    });
  });
}
