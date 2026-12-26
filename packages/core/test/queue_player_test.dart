import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' show FakePlayer, testCapabilities;

const _length = Duration(minutes: 20);

Map<String, Object?> newItem(String id, {String type = 'Episode'}) => {
  'Id': id,
  'Type': type,
  'SeriesId': 's1',
  'RunTimeTicks': _length.inTicks,
  'MediaSources': [
    {
      'Id': id,
      'Container': 'mkv',
      'RunTimeTicks': _length.inTicks,
      'SupportsDirectPlay': true,
      'MediaStreams': <Object>[],
    },
  ],
};

class TestContext {
  TestContext({String type = 'Episode', MemoryStore? personStore, DevicePreferences? device, ServerRoute? route})
    : personStore = personStore ?? MemoryStore(),
      device = device ?? DevicePreferences(MemoryStore()) {
    for (final id in ['e1', 'e2', 'e3']) {
      server.answers['GET /Items/$id'] = newItem(id, type: type);
      server.answers['POST /Items/$id/PlaybackInfo'] = {
        'PlaySessionId': id,
        'MediaSources': newItem(id)['MediaSources'],
      };
    }
    final client = server.client(route: route);
    final queue = PlayQueue();
    sut = QueuePlayer(
      queue: queue,
      library: library,
      extras: VideoExtras(client: client, logger: logger),
      profile: profile,
      connection: Connection(client: client, device: this.device, logger: logger, network: network, now: () => now),
      device: this.device,
      person: person,
      logger: logger,
      now: () => now,
      playback: Playback(
        client: client,
        player: player,
        planner: planner = PlaybackPlanner(
          client: client,
          findCapabilities: () => testCapabilities,
          findPolicy: () => profile.policy,
          now: () => now,
        ),
        reporter: PlaybackReporter(client: client, logger: logger, queue: queue),
        files: files,
        logger: logger,
        now: () => now,
      ),
    );
  }

  final server = FakeServer({
    'GET /Shows/s1/Episodes': {
      'Items': [newItem('e1'), newItem('e2'), newItem('e3')],
    },
    'POST /Sessions/Playing': 204,
    'POST /Sessions/Playing/Progress': 204,
    'POST /Sessions/Playing/Stopped': 204,
  });
  final player = FakePlayer();
  final network = FakeNetwork();
  final logger = MemoryLogger();
  final files = FakeFiles(const {});
  final MemoryStore personStore;
  late final person = PersonPreferences(personStore, 'p');
  late final library = Library(client: server.client(), logger: logger);
  final DevicePreferences device;
  late final profile = Profile(client: server.client(), logger: logger);
  late final QueuePlayer sut;
  late final PlaybackPlanner planner;
  var now = DateTime(2026);

  String? get playing => sut.playback.state.value.item?.id;

  QueuePhase get phase => sut.state.value.phase;

  void addIntro() => server.answers.addAll({
    'GET /Items/e1/Intros': {
      'Items': [newItem('i1', type: 'Video')],
    },
    'GET /Items/i1': newItem('i1', type: 'Video'),
    'POST /Items/i1/PlaybackInfo': {'PlaySessionId': 'i1', 'MediaSources': newItem('i1')['MediaSources']},
  });

  String get queued => sut.queue.state.value.entries.map((entry) => entry.item.id).join(' ');

  Future<void> finishItem() async {
    player.current.position = _length;
    await sut.tick();
    player.current.emit(const PlayerEnded());
    await pumpEventQueue();
  }

  Future<void> playUpTo(Duration position) async {
    player.current.position = position;
    await wait(Duration.zero);
  }

  Future<void> wait(Duration duration) async {
    now = now.add(duration);
    await sut.tick();
    await pumpEventQueue();
  }
}

void main() {
  group('the server', () {
    test('hears at once of a change to the queue, and not of what it said about an item itself', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.playUpTo(const Duration(minutes: 5));
      int count() => ctx.server.to('/Sessions/Playing/Progress').length;
      final before = count();

      ctx.sut.queue.update((item) => item.id == 'e1' ? BaseItemDto({...item.json, 'UserData': const {}}) : item);
      await pumpEventQueue();
      expect(count(), before);

      ctx.sut.queue.setRepeat(RepeatMode.repeatAll);
      await pumpEventQueue();
      expect(count(), before + 1);

      ctx.sut.queue.move(ctx.sut.queue.state.value.entries[2].id, 1);
      await pumpEventQueue();
      expect(count(), before + 2);
    });
  });

  test('the next title is loading for as long as the player of the last one is slow to close', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = TestContext();
      unawaited(ctx.sut.play(BaseItemDto(newItem('e1'))));
      await timers.elapse(Duration.zero);
      final hold = ctx.player.current.holdClose = Completer();

      unawaited(ctx.sut.next());
      await timers.elapse(closingLimit * 5);
      expect((ctx.phase, ctx.player.sessions.length), (QueuePhase.loading, 1));
      hold.complete();
      await timers.elapse(Duration.zero);

      expect((ctx.phase, ctx.playing, ctx.player.sessions.length), (QueuePhase.open, 'e2', 2));
    });
  });

  group('tracks that someone picked on the page', () {
    for (final (what, tracks, isTold) in [
      ('a sound', const TrackChoice(audioIndex: 2), true),
      ('no subtitles', const TrackChoice(subtitleIndex: noSubtitles), true),
      ('only a version', const TrackChoice(sourceId: 'e1'), false),
      ('nothing', const TrackChoice(), false),
    ]) {
      test('are ${isTold ? '' : 'not '}told at once with $what', () async {
        final ctx = TestContext();

        await ctx.sut.play(BaseItemDto(newItem('e1')), tracks: tracks);
        await pumpEventQueue();

        expect(ctx.server.to('/Sessions/Playing/Progress'), hasLength(isTold ? 1 : 0));
      });
    }
  });

  group('sleep', () {
    Map<String, Object?> lastStopped(TestContext ctx) =>
        ctx.server.to('/Sessions/Playing/Stopped').last.body! as Map<String, Object?>;

    Future<TestContext> play({String type = 'Episode'}) async {
      final ctx = TestContext(type: type);
      await ctx.sut.play(BaseItemDto(newItem('e1', type: type)));
      await ctx.playUpTo(const Duration(minutes: 5));
      return ctx;
    }

    test('stops when the time is up, and keeps the place', () async {
      final ctx = await play();
      ctx.sut.sleep.stopIn(const Duration(minutes: 30));

      await ctx.wait(const Duration(minutes: 29, seconds: 59));
      expect(ctx.phase, QueuePhase.open);
      await ctx.wait(const Duration(seconds: 1));

      expect(ctx.phase, QueuePhase.idle);
      expect(lastStopped(ctx)['PositionTicks'], const Duration(minutes: 5).inTicks);
      expect(ctx.sut.sleep.plan.value, isNull);
    });

    test('offers more time in the last minute, also while paused', () async {
      final ctx = await play();
      ctx.sut.sleep.stopIn(const Duration(minutes: 30));
      await ctx.sut.pause();
      await ctx.wait(const Duration(minutes: 28, seconds: 59));
      expect(ctx.sut.offer.value, isNull);

      await ctx.wait(const Duration(seconds: 1));
      expect(ctx.sut.offer.value, const SleepOffer(secondsLeft: 60));
      await ctx.sut.acceptOffer();
      expect(ctx.sut.offer.value, isNull);

      expect(ctx.sut.sleep.left, const Duration(minutes: 11));
      await ctx.wait(const Duration(minutes: 10, seconds: 59));
      expect(ctx.sut.offer.value, const SleepOffer(secondsLeft: 1));
    });

    test('still stops for someone who put the question away', () async {
      final ctx = await play();
      ctx.sut.sleep.stopIn(const Duration(minutes: 30));
      await ctx.wait(const Duration(minutes: 29, seconds: 30));

      ctx.sut.dismissOffer();
      await ctx.wait(const Duration(seconds: 10));
      expect(ctx.sut.offer.value, isNull);
      await ctx.wait(const Duration(seconds: 20));

      expect(ctx.phase, QueuePhase.idle);
    });

    test('is forgotten when the TV was off as the time came', () async {
      final ctx = await play();
      ctx.sut.sleep.stopIn(const Duration(minutes: 30));

      await ctx.wait(const Duration(hours: 9));

      expect(ctx.phase, QueuePhase.open);
      expect(ctx.sut.sleep.plan.value, isNull);
      expect(ctx.sut.offer.value, isNull);
    });

    test('is forgotten when nothing played as the time came', () async {
      final ctx = await play();
      ctx.sut.sleep.stopIn(const Duration(minutes: 30));
      await ctx.wait(const Duration(minutes: 29, seconds: 40));
      await ctx.sut.stop();
      ctx.now = ctx.now.add(const Duration(seconds: 40));

      await ctx.sut.play(BaseItemDto(newItem('e2')));
      await ctx.wait(Duration.zero);

      expect(ctx.phase, QueuePhase.open);
      expect(ctx.sut.sleep.plan.value, isNull);
    });

    test('goes on for whatever is started next, until the time is up', () async {
      final ctx = await play();
      ctx.sut.sleep.stopIn(const Duration(minutes: 30));
      await ctx.sut.stop();
      await ctx.sut.play(BaseItemDto(newItem('e2')));

      await ctx.wait(const Duration(minutes: 30));

      expect(ctx.phase, QueuePhase.idle);
    });

    test('stops after this episode, without announcing the next one', () async {
      final ctx = await play();
      ctx.sut.sleep.stopAfterThis();

      await ctx.playUpTo(_length - const Duration(seconds: 25));
      expect(ctx.sut.offer.value, isA<NextOffer>().having((offer) => offer.secondsLeft, 'seconds left', isNull));
      await ctx.finishItem();

      expect(ctx.phase, QueuePhase.idle);
      expect(ctx.sut.lastPlayed.value!.upNext!.id, 'e2');
      expect(ctx.sut.sleep.plan.value, isNull);
    });

    test('stops after the next episode when someone goes on to that one', () async {
      final ctx = await play();
      ctx.sut.sleep.stopAfterThis();
      await ctx.playUpTo(_length - const Duration(seconds: 25));

      await ctx.sut.acceptOffer();
      await pumpEventQueue();
      expect(ctx.playing, 'e2');
      await ctx.finishItem();

      expect(ctx.phase, QueuePhase.idle);
    });

    test('knows nothing of this episode any more once something else is chosen', () async {
      final ctx = await play();
      ctx.sut.sleep.stopAfterThis();

      await ctx.sut.play(BaseItemDto(newItem('e2')));

      expect(ctx.sut.sleep.plan.value, isNull);
    });

    test('lets a film follow its trailers', () async {
      final ctx = TestContext()..addIntro();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      expect(ctx.playing, 'i1');
      ctx.sut.sleep.stopAfterThis();

      await ctx.finishItem();
      await ctx.wait(upNextCountdown);
      expect(ctx.playing, 'e1');
      await ctx.finishItem();

      expect(ctx.phase, QueuePhase.idle);
    });
  });

  group('getResumePoint', () {
    const place = Duration(minutes: 5);
    final film = BaseItemDto(newItem('e1', type: 'Movie'));

    test('is where the video was left, unless someone wants to see a little again', () {
      final ctx = TestContext();
      expect(ctx.sut.getResumePoint(film, place), place);

      ctx.person.resumeStepBack.value = 10;

      expect(ctx.sut.getResumePoint(film, place), place - const Duration(seconds: 10));
    });

    test('stays out of the very beginning, where the trailers are', () {
      final ctx = TestContext()..person.resumeStepBack.value = 30;

      expect(ctx.sut.getResumePoint(film, const Duration(seconds: 12)), const Duration(seconds: 1));
      expect(ctx.sut.getResumePoint(film, Duration.zero), Duration.zero);
    });

    test('is the exact place for music', () {
      final ctx = TestContext()..person.resumeStepBack.value = 10;

      expect(ctx.sut.getResumePoint(const BaseItemDto({'Id': 's1', 'MediaType': 'Audio'}), place), place);
    });
  });

  group('play', () {
    test('starts an episode without waiting for the ones after it', () async {
      final ctx = TestContext();
      final hold = Completer<Object?>();
      ctx.server.answers['GET /Shows/s1/Episodes'] = hold;

      unawaited(ctx.sut.play(BaseItemDto(newItem('e1'))));
      await pumpEventQueue();
      expect(ctx.playing, 'e1');
      hold.complete({
        'Items': [newItem('e1'), newItem('e2')],
      });
      await pumpEventQueue();

      expect(ctx.sut.queue.state.value.entries.map((entry) => entry.item.id), ['e1', 'e2']);
    });

    test('does not add later episodes to something else started meanwhile', () async {
      final ctx = TestContext();
      final hold = Completer<Object?>();
      ctx.server.answers['GET /Shows/s1/Episodes'] = hold;
      unawaited(ctx.sut.play(BaseItemDto(newItem('e1'))));
      await pumpEventQueue();

      await ctx.sut.playAll([BaseItemDto(newItem('e3'))]);
      hold.complete({
        'Items': [newItem('e1'), newItem('e2')],
      });
      await pumpEventQueue();

      expect(ctx.playing, 'e3');
      expect(ctx.sut.queue.state.value.entries, hasLength(1));
    });

    test('stays silent once nobody is signed in here any more', () async {
      final ctx = TestContext();
      await ctx.sut.close();

      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.sut.playAll([BaseItemDto(newItem('e2'))]);

      expect(ctx.sut.isIdle, isTrue);
      expect(ctx.player.sessions, isEmpty);
    });

    for (final (reason, chosen, expected) in [
      ('by the name it was chosen by', {'Name': 'The Ferry'}, 'The Ferry'),
      ('after its file when it has no other name', const <String, Object?>{}, 'The Ferry (1961) - 1'),
    ]) {
      test('calls a film that is recorded again $reason', () async {
        final ctx = TestContext(type: 'Recording');
        final recording = newItem('e1', type: 'Recording');
        ctx.server.answers['GET /Items/e1'] = {...recording, 'Name': 'The Ferry (1961) - 1'};

        await ctx.sut.play(BaseItemDto({...recording, ...chosen}));

        expect(ctx.sut.state.value.item?.name, expected);
        expect(ctx.sut.playback.state.value.item?.name, expected);
      });
    }

    test('says so when the item cannot be fetched, and tries that one again', () async {
      final ctx = TestContext();
      ctx.server.answers['GET /Items/e1'] = const Sequence([ServerUnreachable(''), 404]);
      await ctx.sut.play(BaseItemDto(newItem('e1')), from: const Duration(minutes: 1));
      expect(ctx.phase, QueuePhase.failed);

      ctx.server.answers['GET /Items/e1'] = newItem('e1');
      await ctx.sut.retry();

      expect(ctx.phase, QueuePhase.open);
      expect(ctx.player.current.log, contains('seek 60'));
    });
  });

  group('intros', () {
    test('play before a film, which then gets the tracks that were picked for it', () async {
      final ctx = TestContext(type: 'Movie')..addIntro();

      await ctx.sut.play(BaseItemDto(newItem('e1', type: 'Movie')), tracks: const TrackChoice(subtitleIndex: 7));
      expect(ctx.playing, 'i1');
      expect(ctx.sut.playback.state.value.subtitleIndex, isNull);
      await ctx.finishItem();

      expect(ctx.playing, 'e1');
      expect(ctx.sut.playback.state.value.subtitleIndex, 7);
    });

    test('that cannot be played are passed over', () async {
      final ctx = TestContext(type: 'Movie')..addIntro();
      ctx.server.answers['POST /Items/i1/PlaybackInfo'] = {'MediaSources': const <Object>[]};

      await ctx.sut.play(BaseItemDto(newItem('e1', type: 'Movie')));
      await pumpEventQueue();

      expect((ctx.playing, ctx.phase), ('e1', QueuePhase.open));
    });

    test('that this person may not see are passed over', () async {
      final ctx = TestContext(type: 'Movie')..addIntro();
      ctx.server.answers['GET /Items/i1'] = 404;

      await ctx.sut.play(BaseItemDto(newItem('e1', type: 'Movie')), tracks: const TrackChoice(subtitleIndex: 7));
      await pumpEventQueue();

      expect((ctx.playing, ctx.phase, ctx.queued), ('e1', QueuePhase.open, 'e1'));
      expect(ctx.sut.playback.state.value.subtitleIndex, 7);
    });

    test('do not come back with Previous', () async {
      final ctx = TestContext(type: 'Movie')..addIntro();
      await ctx.sut.play(BaseItemDto(newItem('e1', type: 'Movie')));

      await ctx.finishItem();

      expect(ctx.queued, 'e1');
    });

    for (final (reason, from, isOn, answer) in [
      ('a film that is resumed', const Duration(minutes: 5), true, null),
      ('someone who does not want them', Duration.zero, false, null),
      ('a server that cannot say', Duration.zero, true, 500),
    ]) {
      test('are left out for $reason', () async {
        final ctx = TestContext(type: 'Movie')..addIntro();
        ctx.person.isCinemaModeOn.value = isOn;
        ctx.server.answers['GET /Items/e1/Intros'] = answer ?? ctx.server.answers['GET /Items/e1/Intros'];

        await ctx.sut.play(BaseItemDto(newItem('e1', type: 'Movie')), from: from);

        expect(ctx.playing, 'e1');
        expect(ctx.sut.queue.state.value.entries, hasLength(1));
      });
    }
  });

  group('a film in parts', () {
    TestContext newContext() {
      final ctx = TestContext(type: 'Movie');
      ctx.server.answers['GET /Items/e1'] = {...newItem('e1', type: 'Movie'), 'PartCount': 2};
      ctx.server.answers['GET /Videos/e1/AdditionalParts'] = {
        'Items': [
          {...newItem('e2', type: 'Video'), 'PartCount': 2},
        ],
      };
      return ctx;
    }

    test('runs on to its next part, ahead of what else is in the queue', () async {
      final ctx = newContext();

      await ctx.sut.playAll([
        for (final id in ['e1', 'e3']) BaseItemDto(newItem(id, type: 'Movie')),
      ]);
      await pumpEventQueue();
      expect(ctx.queued, 'e1 e2 e3');
      await ctx.finishItem();

      expect(ctx.playing, 'e2');
      expect(ctx.queued, 'e1 e2 e3');
    });

    test('begins with the part asked for, and has each of them once also after going back', () async {
      final ctx = newContext();
      final [film, last] = [
        for (final id in ['e1', 'e3']) BaseItemDto(newItem(id, type: 'Movie')),
      ];

      await ctx.sut.playAll(
        [film, last],
        from: const Duration(seconds: 40),
        parts: (files: [BaseItemDto(newItem('e2', type: 'Video'))], start: 0),
      );
      await pumpEventQueue();
      expect((ctx.playing, ctx.sut.playback.position.value), ('e2', const Duration(seconds: 40)));
      await ctx.sut.goTo(ctx.sut.queue.state.value.before);
      await pumpEventQueue();

      expect((ctx.playing, ctx.queued), ('e1', 'e1 e2 e3'));
    });

    test('is played to its end before the sleep timer stops it', () async {
      final ctx = newContext();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e3']) BaseItemDto(newItem(id, type: 'Movie')),
      ]);
      await pumpEventQueue();
      ctx.sut.sleep.stopAfterThis();

      await ctx.finishItem();
      expect(ctx.playing, 'e2');
      await ctx.finishItem();

      expect(ctx.phase, QueuePhase.idle);
    });

    test('leaves a queue alone that someone else decides on', () async {
      final ctx = newContext();
      ctx.sut.queue.adopt([
        QueueEntry(
          id: 'theirs',
          item: BaseItemDto(newItem('e1', type: 'Movie')),
        ),
      ], index: 0);

      await ctx.sut.goTo(ctx.sut.queue.state.value.current);
      await pumpEventQueue();

      expect(ctx.queued, 'e1');
    });
  });

  group('at the end', () {
    test('announces the next episode, then plays it', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));

      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);
      await ctx.wait(const Duration(seconds: 3));
      expect(ctx.sut.state.value.secondsLeft, 5);
      await ctx.wait(const Duration(seconds: 5));

      expect(ctx.playing, 'e2');
      expect(ctx.phase, QueuePhase.open);
    });

    test('waits to be asked when autoplay is off', () async {
      final ctx = TestContext()..profile.isAutoplayOn.value = false;
      await ctx.sut.play(BaseItemDto(newItem('e1')));

      await ctx.finishItem();
      await ctx.wait(const Duration(minutes: 5));

      expect(ctx.phase, QueuePhase.upNext);
      expect(ctx.sut.state.value.secondsLeft, isNull);
    });

    test('does not count while the app is hidden', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.finishItem();

      await ctx.sut.suspend();
      await ctx.wait(const Duration(minutes: 1));
      ctx.sut.resume();
      await ctx.wait(const Duration(seconds: 1));

      expect(ctx.sut.state.value.secondsLeft, 7);
    });

    test('does not count time in which the TV stopped the app altogether', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.finishItem();

      await ctx.sut.suspend();
      ctx.now = ctx.now.add(const Duration(minutes: 1));
      ctx.sut.resume();
      await ctx.wait(const Duration(seconds: 1));

      expect(ctx.sut.state.value.secondsLeft, 7);
    });

    test('is over when the announced episode is taken out of the queue', () async {
      final ctx = TestContext();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(newItem(id)),
      ]);
      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);

      ctx.sut.queue.remove(ctx.sut.queue.state.value.after!.id);
      await pumpEventQueue();

      expect(ctx.sut.isIdle, isTrue);
    });

    test('plays something else that is started while the next one is announced', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.finishItem();

      await ctx.sut.playAll([BaseItemDto(newItem('e3'))]);

      expect(ctx.playing, 'e3');
      expect(ctx.phase, QueuePhase.open);
    });

    test('runs straight on to anything but an episode', () async {
      final ctx = TestContext(type: 'Audio');
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(newItem(id, type: 'Audio')),
      ]);

      await ctx.finishItem();

      expect(ctx.playing, 'e2');
    });

    test('lets the screen of the video rest once nothing follows, not between two episodes', () async {
      final ctx = TestContext();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(newItem(id)),
      ]);
      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);
      await ctx.wait(upNextCountdown);
      expect((ctx.playing, ctx.player.rests), ('e2', 0));

      await ctx.sut.stop();

      expect(ctx.player.rests, 1);
    });

    test('lets the device rest while the app is out of sight, unless somebody is back by then', () async {
      final ctx = TestContext(type: 'Movie');
      await ctx.sut.play(BaseItemDto(newItem('e1', type: 'Movie')));

      await ctx.sut.suspend();
      expect((ctx.player.rests, ctx.player.current.isClosed), (1, true));
      ctx.sut.resume();
      await ctx.sut.togglePause();
      final leaving = ctx.sut.suspend();
      ctx.sut.resume();
      await leaving;

      expect(ctx.player.rests, 1);
    });

    test('lets no screen rest for something that starts while the last one stops', () async {
      final ctx = TestContext();
      await ctx.sut.playAll([BaseItemDto(newItem('e1'))]);

      final stopping = ctx.sut.stop();
      await ctx.sut.playAll([BaseItemDto(newItem('e3'))]);
      await stopping;

      expect((ctx.playing, ctx.player.rests), ('e3', 0));
    });

    test('is over after the last one', () async {
      final ctx = TestContext(type: 'Movie');
      await ctx.sut.play(BaseItemDto(newItem('e1', type: 'Movie')));

      await ctx.finishItem();

      expect(ctx.sut.isIdle, isTrue);
      expect(ctx.player.sessions.every((session) => session.isClosed), isTrue);
    });
  });

  group('keys for playing', () {
    Future<TestContext> newAnnounced() async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);
      return ctx;
    }

    Future<TestContext> newFailed() async {
      final ctx = TestContext();
      final answer = ctx.server.answers['GET /Items/e1'];
      ctx.server.answers['GET /Items/e1'] = 500;
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      expect(ctx.sut.hasFailed, isTrue);
      ctx.server.answers['GET /Items/e1'] = answer;
      return ctx;
    }

    for (final (name, press) in <(String, Future<void> Function(QueuePlayer))>[
      ('play', (sut) => sut.unpause()),
      ('play and pause', (sut) => sut.togglePause()),
    ]) {
      test('$name starts the episode that is announced', () async {
        final ctx = await newAnnounced();

        await press(ctx.sut);

        expect((ctx.playing, ctx.sut.playback.state.value.phase), ('e2', PlaybackPhase.playing));
      });

      test('$name tries again what failed', () async {
        final ctx = await newFailed();

        await press(ctx.sut);

        expect((ctx.playing, ctx.sut.playback.state.value.phase), ('e1', PlaybackPhase.playing));
      });
    }

    test('pause keeps the announced episode from starting by itself', () async {
      final ctx = await newAnnounced();

      await ctx.sut.pause();
      await ctx.wait(upNextCountdown);
      expect((ctx.phase, ctx.sut.state.value.secondsLeft), (QueuePhase.upNext, null));
      await ctx.sut.unpause();

      expect((ctx.playing, ctx.sut.playback.state.value.phase), ('e2', PlaybackPhase.playing));
    });

    test('previous plays the episode that just ended once more', () async {
      final ctx = await newAnnounced();

      await ctx.sut.previous();

      expect((ctx.playing, ctx.sut.playback.state.value.phase), ('e1', PlaybackPhase.playing));
      expect(ctx.sut.playback.position.value, Duration.zero);
    });
  });

  group('previous', () {
    test('goes further back than the episode someone started with, one at a time', () async {
      final ctx = TestContext();
      ctx.server.answers['GET /Shows/s1/Episodes'] = {
        'Items': [newItem('e1'), newItem('e2'), newItem('e3')],
      };
      await ctx.sut.play(BaseItemDto(newItem('e3')));
      await pumpEventQueue();
      expect(ctx.queued, startsWith('e2 e3'));

      await ctx.sut.previous();
      await pumpEventQueue();
      expect(ctx.playing, 'e2');
      expect(ctx.queued, startsWith('e1 e2 e3'));
      await ctx.sut.previous();
      await pumpEventQueue();

      expect(ctx.playing, 'e1');
      expect(ctx.queued, startsWith('e1 e2 e3'));
    });

    test('starts over first, and goes back when pressed at the start', () async {
      final ctx = TestContext();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(newItem(id)),
      ], start: 1);
      await ctx.sut.playback.seekTo(const Duration(minutes: 1));

      await ctx.sut.previous();
      expect((ctx.playing, ctx.sut.playback.position.value), ('e2', Duration.zero));
      await ctx.sut.previous();

      expect(ctx.playing, 'e1');
    });
  });

  group('while the next one loads', () {
    /// A minute into the first episode, someone presses Next. The server takes its time.
    Future<(TestContext, Completer<Object?>)> goOn({bool isPaused = false}) async {
      final ctx = TestContext();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(newItem(id)),
      ]);
      await ctx.playUpTo(const Duration(minutes: 1));
      if (isPaused) {
        await ctx.sut.pause();
      }
      final hold = Completer<Object?>();
      ctx.server.answers['GET /Items/e2'] = hold;
      unawaited(ctx.sut.next());
      await pumpEventQueue();
      return (ctx, hold);
    }

    test('pausing holds for it', () async {
      final (ctx, hold) = await goOn();

      await ctx.sut.togglePause();
      hold.complete(newItem('e2'));
      await pumpEventQueue();

      expect((ctx.playing, ctx.sut.playback.state.value.phase), ('e2', PlaybackPhase.paused));
    });

    test('it plays all the same when the one before was paused', () async {
      final (ctx, hold) = await goOn(isPaused: true);

      hold.complete(newItem('e2'));
      await pumpEventQueue();

      expect((ctx.playing, ctx.sut.playback.state.value.phase), ('e2', PlaybackPhase.playing));
    });

    test('Previous goes back to the one before', () async {
      final (ctx, _) = await goOn();
      expect(ctx.sut.playback.position.value, Duration.zero);

      await ctx.sut.previous();

      expect(ctx.sut.queue.state.value.current?.item.id, 'e1');
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    });

    test('the server still hears how far the one before got', () async {
      final (ctx, _) = await goOn();

      final stopped = ctx.server.to('/Sessions/Playing/Stopped').single.body! as Map<String, Object?>;
      expect(stopped['PositionTicks'], const Duration(minutes: 1).inTicks);
    });
  });

  group('the choices someone made', () {
    const tracks = [
      {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'Language': 'eng'},
      {'Type': 'Audio', 'Index': 2, 'Codec': 'ac3', 'Language': 'dan'},
    ];

    Map<String, Object?> newVersion(String id, {required String name}) => {
      ...(newItem(id)['MediaSources']! as List<Map<String, Object?>>).single,
      'Name': name,
      'DefaultAudioStreamIndex': 1,
      'MediaStreams': tracks,
    };

    TestContext newContext() {
      final ctx = TestContext();
      for (final id in ['e1', 'e2']) {
        final sources = [newVersion(id, name: 'HD'), newVersion('$id-uhd', name: '4K')];
        ctx.server.answers
          ..['GET /Items/$id'] = {...newItem(id), 'MediaSources': sources}
          ..['POST /Items/$id/PlaybackInfo'] = {'PlaySessionId': id, 'MediaSources': sources};
      }
      return ctx;
    }

    PlaybackState state(TestContext ctx) => ctx.sut.playback.state.value;

    test('hold for the next episode', () async {
      final ctx = newContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')), tracks: const TrackChoice(sourceId: 'e1-uhd', audioIndex: 2));

      await ctx.sut.next();
      await pumpEventQueue();

      expect((state(ctx).source?.id, state(ctx).audioIndex), ('e2-uhd', 2));
    });

    test('hold when the next episode comes only at the second try', () async {
      final ctx = newContext();
      final next = ctx.server.answers['GET /Items/e2'];
      ctx.server.answers['GET /Items/e2'] = 500;
      await ctx.sut.play(BaseItemDto(newItem('e1')), tracks: const TrackChoice(audioIndex: 2));
      await ctx.sut.next();

      ctx.server.answers['GET /Items/e2'] = next;
      await ctx.sut.retry();

      expect((ctx.playing, state(ctx).audioIndex), ('e2', 2));
    });

    test('are left to the server when this person does not want them remembered', () async {
      final ctx = newContext();
      ctx.profile.isAudioRemembered.value = false;
      await ctx.sut.play(BaseItemDto(newItem('e1')), tracks: const TrackChoice(audioIndex: 2));

      await ctx.sut.next();
      await pumpEventQueue();

      expect(state(ctx).audioIndex, 1);
    });

    test('hold in another version, which goes on where the last one was', () async {
      final ctx = newContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')), tracks: const TrackChoice(audioIndex: 2));
      await ctx.playUpTo(const Duration(minutes: 5));

      await ctx.sut.selectVersion('e1-uhd');
      await pumpEventQueue();

      expect((state(ctx).source?.id, state(ctx).audioIndex), ('e1-uhd', 2));
      expect(ctx.player.current.log, contains('seek 300'));
      expect(ctx.player.sessions, hasLength(2));
    });

    test('do not open the same version again, or one that does not exist', () async {
      final ctx = newContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));

      await ctx.sut.selectVersion('e1');
      await ctx.sut.selectVersion('nothing');

      expect(ctx.player.sessions, hasLength(1));
    });
  });

  group('what nobody chose', () {
    Map<String, Object?> newVersion(String id, {required int width}) => {
      ...(newItem('e1')['MediaSources']! as List<Map<String, Object?>>).single,
      'Id': id,
      'DefaultAudioStreamIndex': 1,
      'MediaStreams': [
        {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'Width': width},
        {'Type': 'Audio', 'Index': 1, 'Codec': 'truehd', 'Channels': 8, 'Language': 'eng'},
        {'Type': 'Audio', 'Index': 2, 'Codec': 'ac3', 'Channels': 6, 'Language': 'eng'},
      ],
    };

    TestContext newContext({Map<String, Object?> marks = const {}}) {
      final sources = [newVersion('e1', width: 7680), newVersion('hd', width: 1920)];
      return TestContext()
        ..server.answers['GET /Items/e1'] = {...newItem('e1'), 'MediaSources': sources, 'UserData': marks}
        ..server.answers['POST /Items/e1/PlaybackInfo'] = {'PlaySessionId': 'e1', 'MediaSources': sources};
    }

    (String?, int?) playing(TestContext ctx) {
      final PlaybackState(:source, :audioIndex) = ctx.sut.playback.state.value;
      return (source?.id, audioIndex);
    }

    test('is what the device plays without help', () async {
      final ctx = newContext();

      await ctx.sut.play(BaseItemDto(newItem('e1')));

      expect(playing(ctx), ('hd', 2));
    });

    test('never comes before what someone chose', () async {
      final ctx = newContext();

      await ctx.sut.play(BaseItemDto(newItem('e1')), tracks: const TrackChoice(sourceId: 'e1', audioIndex: 1));

      expect(playing(ctx), ('e1', 1));
    });

    test('is the version someone stopped in, with the sound it had', () async {
      final ctx = newContext(marks: {'PlaybackPositionTicks': 6000000000, 'LastPlayedDate': '2026-01-01T00:00:00Z'});

      await ctx.sut.play(BaseItemDto(newItem('e1')));

      expect(playing(ctx), ('e1', 1));
    });

    test('is not taken for a choice someone made before, when the server remembers none', () async {
      final ctx = newContext(marks: {'LastPlayedDate': '2026-01-01T00:00:00Z'});
      ctx.profile.isAudioRemembered.value = false;

      await ctx.sut.play(BaseItemDto(newItem('e1')));

      expect(playing(ctx), ('hd', 2));
    });
  });

  group('what someone chose for a series', () {
    const tracks = [
      {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'Language': 'eng'},
      {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'Language': 'jpn'},
      {'Type': 'Subtitle', 'Index': 3, 'Codec': 'subrip', 'Language': 'eng', 'IsTextSubtitleStream': true},
      {'Type': 'Subtitle', 'Index': 4, 'Codec': 'subrip', 'Language': 'dan', 'IsTextSubtitleStream': true},
    ];

    TestContext newContext([TestContext? before]) {
      final ctx = TestContext(personStore: before?.personStore);
      for (final id in ['e1', 'e2']) {
        final source = {
          ...(newItem(id)['MediaSources']! as List<Map<String, Object?>>).single,
          'DefaultAudioStreamIndex': 1,
          'DefaultSubtitleStreamIndex': 4,
          'MediaStreams': tracks,
        };
        ctx.server.answers
          ..['GET /Items/$id'] = {
            ...newItem(id),
            'MediaSources': [source],
          }
          ..['POST /Items/$id/PlaybackInfo'] = {
            'PlaySessionId': id,
            'MediaSources': [source],
          };
      }
      return ctx;
    }

    (int?, int?) playing(TestContext ctx) {
      final PlaybackState(:audioIndex, :subtitleIndex) = ctx.sut.playback.state.value;
      return (audioIndex, subtitleIndex);
    }

    Future<TestContext> playAnotherDay(TestContext before, [String id = 'e2']) async {
      final ctx = newContext(before);
      await ctx.sut.play(BaseItemDto(newItem(id)));
      return ctx;
    }

    test('holds on another day', () async {
      final ctx = newContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.sut.selectAudio(2);
      await ctx.sut.selectSubtitle(3);

      expect(playing(await playAnotherDay(ctx)), (2, 3));
    });

    test('also when that was to have no subtitles', () async {
      final ctx = newContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.sut.selectSubtitle(null);

      expect(playing(await playAnotherDay(ctx)), (1, null));
    });

    test('also when it was picked before playing', () async {
      final ctx = newContext();
      final episode = await ctx.library.getItem('e1');
      await ctx.sut.play(episode, tracks: const TrackChoice(audioIndex: 2));

      expect(playing(await playAnotherDay(ctx)), (2, 4));
    });

    test('is not what merely happened to be on', () async {
      final ctx = newContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.sut.next();

      expect(ctx.personStore.values, isEmpty);
    });

    test('gives way to what is picked for one episode', () async {
      final ctx = newContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.sut.selectAudio(2);

      final next = newContext(ctx);
      await next.sut.play(BaseItemDto(newItem('e2')), tracks: const TrackChoice(audioIndex: 1, subtitleIndex: 3));

      expect(playing(next), (1, 3));
    });

    test('goes before what the last video had', () async {
      final ctx = newContext();
      ctx.person.rememberTracks('s1', const SeriesTracks(audio: TrackTraits(language: 'jpn', place: 0)));
      await ctx.sut.playAll([
        BaseItemDto(newItem('e1')),
        BaseItemDto(newItem('e2')),
      ], tracks: const TrackChoice(audioIndex: 1));

      await ctx.sut.next();
      await pumpEventQueue();

      expect(playing(ctx), (2, 4));
    });

    test('is neither kept nor used against the settings of this person', () async {
      final ctx = newContext();
      ctx.person.rememberTracks(
        's1',
        const SeriesTracks(audio: TrackTraits(language: 'jpn', place: 1), areSubtitlesOff: true),
      );
      ctx.profile.isAudioRemembered.value = false;
      ctx.profile.areSubtitlesRemembered.value = false;
      final before = {...ctx.personStore.values};

      await ctx.sut.play(BaseItemDto(newItem('e1')));
      expect(playing(ctx), (1, 4));
      await ctx.sut.selectAudio(2);
      await ctx.sut.selectSubtitle(3);

      expect(ctx.personStore.values, before);
    });

    test('does not hold for films', () async {
      final ctx = newContext();
      ctx.server.answers['GET /Items/e1'] = {...ctx.server.answers['GET /Items/e1']! as Map<String, Object?>}
        ..remove('SeriesId');
      await ctx.sut.play(BaseItemDto(newItem('e1')));

      await ctx.sut.selectAudio(2);

      expect(ctx.personStore.values, isEmpty);
    });
  });

  group('the languages someone wants', () {
    Map<String, Object?> newVersion(
      String id, {
      required List<String> audio,
      List<String> subtitles = const [],
      int? given,
      int? givenSubtitle,
    }) => {
      ...(newItem(id)['MediaSources']! as List<Map<String, Object?>>).single,
      'DefaultAudioStreamIndex': given,
      'DefaultSubtitleStreamIndex': givenSubtitle,
      'MediaStreams': [
        for (final (index, language) in audio.indexed)
          {'Type': 'Audio', 'Index': index, 'Codec': 'aac', 'Language': language},
        for (final (index, language) in subtitles.indexed)
          {
            'Type': 'Subtitle',
            'Index': audio.length + index,
            'Codec': 'subrip',
            'Language': language,
            'IsTextSubtitleStream': true,
          },
      ],
    };

    TestContext newContext(Map<String, Object?> first, Map<String, Object?> second) {
      final ctx = TestContext();
      for (final version in [first, second]) {
        final id = version['Id']! as String;
        ctx.server.answers
          ..['GET /Items/$id'] = {
            ...newItem(id),
            'MediaSources': [version],
          }
          ..['POST /Items/$id/PlaybackInfo'] = {
            'PlaySessionId': id,
            'MediaSources': [version],
          };
      }
      ctx.profile.audioLanguage.value = 'dan';
      ctx.profile.subtitleLanguage.value = 'dan';
      return ctx;
    }

    (int?, int?) playing(TestContext ctx) {
      final PlaybackState(:audioIndex, :subtitleIndex) = ctx.sut.playback.state.value;
      return (audioIndex, subtitleIndex);
    }

    test('are back in the next episode when one has gone without them', () async {
      final ctx = newContext(
        newVersion('e1', audio: ['jpn', 'eng'], subtitles: ['eng'], given: 0),
        newVersion('e2', audio: ['jpn', 'dan'], subtitles: ['eng', 'dan'], given: 1, givenSubtitle: 3),
      );
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      expect(playing(ctx), (0, null));

      await ctx.sut.next();
      await pumpEventQueue();

      expect(playing(ctx), (1, 3));
    });

    group('stay away after a choice by hand', () {
      /// Someone who wants Danish gets it only in the last one of these. [seriesIds] are null for films.
      TestContext newLineup({
        required List<String?> seriesIds,
        List<String> second = const ['eng', 'dan'],
        bool isUnnoted = false,
      }) {
        final ctx = newContext(
          newVersion('e1', audio: ['jpn', 'eng'], subtitles: ['eng'], given: 0, givenSubtitle: 2),
          newVersion(
            'e2',
            audio: ['jpn', 'eng'],
            subtitles: second,
            given: 0,
            givenSubtitle: second.contains('dan') ? 3 : null,
          ),
        );
        final version = newVersion(
          'e3',
          audio: ['jpn', 'dan', 'eng'],
          subtitles: ['eng', 'dan'],
          given: 1,
          givenSubtitle: 4,
        );
        ctx.server.answers['GET /Items/e3'] = {
          ...newItem('e3'),
          'MediaSources': [version],
        };
        ctx.server.answers['POST /Items/e3/PlaybackInfo'] = {
          'PlaySessionId': 'e3',
          'MediaSources': [version],
        };
        for (final (index, seriesId) in seriesIds.indexed) {
          final answer = 'GET /Items/e${index + 1}';
          ctx.server.answers[answer] = {
            ...ctx.server.answers[answer]! as Map<String, Object?>,
            'Type': seriesId == null ? 'Movie' : 'Episode',
            'SeriesId': seriesId,
          };
        }
        ctx.sut.isUnnoted.value = isUnnoted;
        return ctx;
      }

      Future<void> playAll(TestContext ctx) => ctx.sut.playAll([
        for (final id in ['e1', 'e2', 'e3']) BaseItemDto(ctx.server.answers['GET /Items/$id']! as Map<String, Object?>),
      ]);

      Future<void> goOn(TestContext ctx) async {
        await ctx.sut.next();
        await pumpEventQueue();
      }

      const films = [null, null, null];
      const episodes = ['s1', 's1', 's1'];
      for (final (name, seriesIds, isUnnoted) in [
        ('films', films, false),
        ('films while nothing is noted', films, true),
        ('episodes', episodes, false),
        ('episodes while nothing is noted', episodes, true),
        ('a film between episodes', ['s1', null, 's1'], false),
        ('episodes of several series', ['s1', 's2', 's3'], false),
      ]) {
        test('that was to have no subtitles, for $name', () async {
          final ctx = newLineup(seriesIds: seriesIds, isUnnoted: isUnnoted);
          await playAll(ctx);
          expect(playing(ctx), (0, 2));
          await ctx.sut.selectSubtitle(null);

          await goOn(ctx);
          expect(playing(ctx).$2, isNull);

          await goOn(ctx);
          expect(playing(ctx).$2, isNull);
        });
      }

      test('that was for other sound', () async {
        final ctx = newLineup(seriesIds: films);
        await playAll(ctx);
        await ctx.sut.selectAudio(1);

        await goOn(ctx);
        expect(playing(ctx), (1, 3));

        await goOn(ctx);
        expect(playing(ctx), (2, 4));
      });

      test('also when there was nothing to choose from in between', () async {
        final ctx = newLineup(seriesIds: films, second: const []);
        await playAll(ctx);
        await ctx.sut.selectSubtitle(null);

        await goOn(ctx);
        await goOn(ctx);

        expect((ctx.playing, playing(ctx).$2), ('e3', null));
      });

      test('that differs from what was kept for the series before', () async {
        final ctx = newLineup(seriesIds: episodes, isUnnoted: true);
        ctx.person.rememberTracks('s1', const SeriesTracks(subtitle: TrackTraits(language: 'eng', place: 0)));
        await playAll(ctx);
        expect(playing(ctx).$2, 2);
        await ctx.sut.selectSubtitle(null);

        await goOn(ctx);

        expect(playing(ctx).$2, isNull);
      });

      test('but not in a series with a choice of its own, which is kept as it is', () async {
        final ctx = newLineup(seriesIds: ['s1', 's2', 's2']);
        const ofOther = SeriesTracks(subtitle: TrackTraits(language: 'eng', place: 0));
        ctx.person.rememberTracks('s2', ofOther);
        await playAll(ctx);
        await ctx.sut.selectSubtitle(null);

        await goOn(ctx);
        expect(playing(ctx).$2, 2);
        await ctx.sut.selectAudio(1);
        await goOn(ctx);

        expect(playing(ctx), (2, 3));
        expect(ctx.person.tracksOfSeries('s2').toJson(), containsPair('subtitle', ofOther.subtitle!.toJson()));
      });

      test('until something else is asked for', () async {
        final ctx = newLineup(seriesIds: films);
        await playAll(ctx);
        await ctx.sut.selectSubtitle(null);

        await playAll(ctx);
        expect(playing(ctx).$2, 2);
        await goOn(ctx);

        expect(playing(ctx).$2, 3);
      });

      test('unless the person does not want it remembered', () async {
        final ctx = newLineup(seriesIds: films);
        ctx.profile.areSubtitlesRemembered.value = false;
        await playAll(ctx);
        await ctx.sut.selectSubtitle(null);

        await goOn(ctx);

        expect(playing(ctx).$2, 3);
      });
    });

    group('when the first is missing', () {
      final version = newVersion(
        'e1',
        audio: ['jpn', 'fre', 'eng'],
        subtitles: ['ita', 'eng', 'fre'],
        given: 0,
        givenSubtitle: 3,
      );

      /// Someone who wants Danish, else English, else French.
      TestContext newFallback({Map<String, Object?>? version2, Map<String, Object?> marks = const {}}) {
        final ctx = newContext(version, version2 ?? newVersion('e2', audio: ['jpn'], given: 0));
        ctx.server.answers['GET /Items/e1'] = {
          ...ctx.server.answers['GET /Items/e1']! as Map<String, Object?>,
          'UserData': marks,
        };
        for (final others in [ctx.person.otherAudioLanguages, ctx.person.otherSubtitleLanguages]) {
          others[0].value = 'eng';
          others[2].value = 'fre';
        }
        return ctx;
      }

      test('give way to the next one, for sound and for subtitles', () async {
        final ctx = newFallback();
        ctx.profile.subtitleMode.value = SubtitleChoice.always.value;

        await ctx.sut.play(BaseItemDto(newItem('e1')));

        expect(playing(ctx), (2, 4));
      });

      test('need no subtitles for sound that is understood', () async {
        final ctx = newFallback();
        ctx.profile.subtitleMode.value = SubtitleChoice.smart.value;

        await ctx.sut.play(BaseItemDto(newItem('e1')));

        expect(playing(ctx), (2, null));
      });

      test('come after what was picked, or chosen for the series', () async {
        final ctx = newFallback();
        ctx.person.rememberTracks('s1', const SeriesTracks(subtitle: TrackTraits(language: 'ita', place: 0)));

        await ctx.sut.play(BaseItemDto(newItem('e1')), tracks: const TrackChoice(audioIndex: 0));

        expect(playing(ctx), (0, 3));
      });

      test('are left to the server in a video someone has watched before', () async {
        final ctx = newFallback(marks: {'LastPlayedDate': '2026-01-01T00:00:00Z'});

        await ctx.sut.play(BaseItemDto(newItem('e1')));

        expect(playing(ctx), (0, 3));
      });

      test('come back one by one in the next episodes', () async {
        final ctx = newFallback(
          version2: newVersion('e2', audio: ['eng', 'dan'], subtitles: ['dan'], given: 1),
        );
        await ctx.sut.play(BaseItemDto(newItem('e1')));

        await ctx.sut.next();
        await pumpEventQueue();

        expect(playing(ctx), (1, null));
      });

      test('are played by the device itself where it can', () async {
        final ctx = newFallback();
        final sound = [
          for (final (index, codec) in ['ac3', 'truehd', 'ac3'].indexed)
            {'Type': 'Audio', 'Index': index, 'Codec': codec, 'Channels': 6, 'Language': index == 0 ? 'jpn' : 'eng'},
        ];
        ctx.server.answers['GET /Items/e1'] = {
          ...newItem('e1'),
          'MediaSources': [
            {...version, 'MediaStreams': sound},
          ],
        };

        await ctx.sut.play(BaseItemDto(newItem('e1')));

        expect(playing(ctx).$1, 2);
      });
    });
  });

  group('the ways to play a video', () {
    for (final (name, policy, ways) in [
      ('are all of them', const <String, Object?>{}, Delivery.values),
      (
        'leave out what someone may not have converted',
        const {'EnableVideoPlaybackTranscoding': false},
        [Delivery.original, Delivery.repackaged],
      ),
      (
        'are none when only the file is left',
        const {'EnableVideoPlaybackTranscoding': false, 'EnablePlaybackRemuxing': false},
        const <Delivery>[],
      ),
    ]) {
      test(name, () async {
        final ctx = TestContext()..profile.user.value = UserDto({'Policy': policy});
        await ctx.sut.play(BaseItemDto(newItem('e1')));

        expect(ctx.sut.deliveries, ways);
      });
    }
  });

  group('the quality', () {
    test('holds from now on, for where this device is', () async {
      final ctx = TestContext();
      ctx.server.answers['GET /System/Endpoint'] = {'IsInNetwork': false};
      await ctx.sut.play(BaseItemDto(newItem('e1')));

      await ctx.sut.setQuality(const Quality.upTo(4000000));
      await pumpEventQueue();

      expect((ctx.device.quality.value, ctx.device.qualityAway.value), (Quality.best, const Quality.upTo(4000000)));
      expect(ctx.sut.playback.state.value.maxBitrate, 4000000);
      expect(ctx.player.sessions, hasLength(2));
    });

    group('with a codec', () {
      const custom = CustomQuality(codec: 'hevc', lines: 720, most: 3000000);

      test('holds from now on and is remembered for the person', () async {
        final ctx = TestContext();
        await ctx.sut.play(BaseItemDto(newItem('e1')));

        await ctx.sut.setQuality(const Quality.custom(custom));

        expect(ctx.device.quality.value, const Quality.custom(custom));
        expect(ctx.person.customQuality.value, custom);
        expect(ctx.sut.playback.state.value.quality, const Quality.custom(custom));
      });

      test('is still remembered after somebody chose another one', () async {
        final ctx = TestContext();
        await ctx.sut.play(BaseItemDto(newItem('e1')));
        await ctx.sut.setQuality(const Quality.custom(custom));

        await ctx.sut.setQuality(Quality.best);

        expect(ctx.person.customQuality.value, custom);
        expect(ctx.sut.playback.state.value.quality, Quality.best);
      });

      test('is kept without holding where somebody chooses it for another place', () {
        final ctx = TestContext();
        final file = BaseItemDto(newItem('e1')).mediaSources.first;
        ctx.planner.slowCodecs.note('hevc', file, custom: custom);

        ctx.sut.keepCustom(Quality.best);
        expect(ctx.person.customQuality.value, isNull);
        expect(ctx.planner.slowCodecs.isTooSlow('hevc', file, custom: custom), isTrue);

        ctx.sut.keepCustom(const Quality.custom(custom));
        expect(ctx.person.customQuality.value, custom);
        expect(ctx.planner.slowCodecs.isTooSlow('hevc', file, custom: custom), isFalse);
        expect(ctx.device.quality.value, Quality.best);
      });

      test('is there for the next title', () async {
        final ctx = TestContext();
        ctx.device.quality.value = const Quality.custom(custom);

        await ctx.sut.play(BaseItemDto(newItem('e1')));

        expect(ctx.sut.playback.state.value.quality, const Quality.custom(custom));
      });

      test('is no limit for somebody whom the server converts nothing for', () async {
        final ctx = TestContext();
        ctx.profile.user.value = const UserDto({
          'Policy': {'EnableVideoPlaybackTranscoding': false},
        });
        ctx.device.quality.value = const Quality.custom(custom);

        await ctx.sut.play(BaseItemDto(newItem('e1')));

        expect(ctx.sut.playback.state.value.quality, Quality.best);
      });
    });

    test('goes back to how it was before anyone chose', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.sut.setQuality(const Quality.upTo(4000000));

      await ctx.sut.setQuality(null);
      await pumpEventQueue();

      expect(ctx.device.quality.value, Quality.best);
      expect(ctx.sut.playback.state.value.quality, Quality.best);
    });

    test('follows the line when nobody chose one, without calling it a choice', () async {
      final ctx = TestContext();
      ctx.server.answers
        ..['GET /System/Endpoint'] = {'IsInNetwork': false}
        ..['GET /Playback/BitrateTest'] = () {
          ctx.now = ctx.now.add(const Duration(seconds: 1));
          return null;
        };

      await ctx.sut.play(BaseItemDto(newItem('e1')));

      final body = ctx.server.to('/Items/e1/PlaybackInfo').single.body! as Map<String, Object?>;
      expect(body['MaxStreamingBitrate'], 8000000 * usableSpeed);
      expect(ctx.sut.playback.state.value.maxBitrate, isNull);
    });
  });

  test('the picture size holds for the videos that follow', () async {
    final ctx = TestContext();
    ctx.device.pictureShape.value = PictureShape.zoom;
    await ctx.sut.play(BaseItemDto(newItem('e1')));
    expect(ctx.player.shape, PictureShape.zoom);

    ctx.sut.setPictureShape(PictureShape.stretch);

    expect((ctx.player.shape, ctx.device.pictureShape.value), (PictureShape.stretch, PictureShape.stretch));
  });

  group('the subtitles someone usually reads', () {
    Future<TestContext> newWatching({String? language, SubtitleChoice mode = SubtitleChoice.standard}) async {
      final own = (newItem('e1')['MediaSources']! as List<Map<String, Object?>>).single;
      const text = {'Type': 'Subtitle', 'Codec': 'subrip', 'IsTextSubtitleStream': true};
      final sources = [
        {
          ...own,
          'MediaStreams': [
            {...text, 'Index': 0, 'Language': 'dan'},
            {...text, 'Index': 1, 'Language': 'eng', 'IsForced': true},
          ],
        },
      ];
      final ctx = TestContext();
      ctx.server.answers
        ..['GET /Sessions'] = const <Object>[]
        ..['GET /Users/Me'] = {
          'Id': 'u1',
          'Configuration': {'SubtitleMode': mode.value, 'SubtitleLanguagePreference': language},
        }
        ..['GET /Items/e1'] = {...newItem('e1'), 'MediaSources': sources}
        ..['POST /Items/e1/PlaybackInfo'] = {'PlaySessionId': 'e1', 'MediaSources': sources};
      await ctx.profile.load();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      return ctx;
    }

    Future<void> watch(TestContext ctx, Duration duration) async {
      const second = Duration(seconds: 1);
      for (var watched = Duration.zero; watched < duration; watched += second) {
        ctx.player.current.position += second;
        await ctx.wait(second);
      }
    }

    test('are asked for once the video has run well for a while, and only once', () async {
      final ctx = await newWatching(language: 'dan');
      final nearly = subtitleRestraint - const Duration(seconds: 2);
      await watch(ctx, nearly);
      await ctx.wait(standstillLimit);
      expect(ctx.sut.playback.state.value.isStalled, isTrue);
      await watch(ctx, nearly);
      expect(ctx.files.asked, isEmpty);

      await watch(ctx, subtitleRestraint * 3);

      expect(ctx.files.asked, hasLength(1));
    });

    for (final (what, mode, language, count) in [
      ('forced ones', SubtitleChoice.onlyForced, null, 1),
      ('none in a language that is not there', SubtitleChoice.always, 'fre', 0),
      ('none without a language', SubtitleChoice.standard, null, 0),
      ('none for those who want none', SubtitleChoice.none, 'dan', 0),
    ]) {
      test('are $what', () async {
        final ctx = await newWatching(mode: mode, language: language);

        await watch(ctx, subtitleRestraint * 2);

        expect(ctx.files.asked, hasLength(count));
      });
    }
  });

  group('chapters', () {
    const chapters = [
      {'StartPositionTicks': 0, 'Name': 'Opening', 'ImageTag': 'tag0'},
      {'StartPositionTicks': 600000000, 'Name': 'Later'},
    ];

    test('come with the item, and go with it', () async {
      final ctx = TestContext();
      ctx.server.answers['GET /Items/e1'] = {...newItem('e1'), 'Chapters': chapters};
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await pumpEventQueue();

      expect(ctx.sut.chapters.value.map((chapter) => (chapter.name, chapter.start.inSeconds)), [
        ('Opening', 0),
        ('Later', 60),
      ]);
      expect(ctx.sut.chapters.value.indexAt(const Duration(seconds: 59)), 0);
      expect(ctx.sut.chapters.value.first.picture?.uri(ctx.server.client(), width: 80).path, endsWith('/Chapter/0'));
      await ctx.sut.next();

      expect(ctx.sut.chapters.value, isEmpty);
    });

    for (final (name, tryAgain) in <(String, Future<void> Function(QueuePlayer sut))>[
      ('again', (sut) => sut.retry()),
      ('another way', (sut) => sut.selectDelivery(Delivery.converted)),
    ]) {
      test('come with a video that only plays when it is tried $name', () async {
        final ctx = TestContext();
        ctx.server.answers['GET /Items/e1'] = {...newItem('e1'), 'Chapters': chapters};
        final answer = ctx.server.answers['POST /Items/e1/PlaybackInfo']! as Map<String, Object?>;
        final source = (answer['MediaSources']! as List<Map<String, Object?>>).single;
        ctx.server.answers['POST /Items/e1/PlaybackInfo'] = {
          ...answer,
          'MediaSources': [
            {...source, 'TranscodingUrl': '/videos/e1/master.m3u8'},
          ],
        };
        ctx.player.failures.addAll(['no', 'no', 'no']);
        await ctx.sut.play(BaseItemDto(newItem('e1')));
        expect(ctx.sut.hasFailed, isTrue);
        expect(ctx.sut.chapters.value, isEmpty);

        await tryAgain(ctx.sut);
        await pumpEventQueue();

        expect(ctx.sut.hasFailed, isFalse);
        expect(ctx.sut.chapters.value, hasLength(2));
      });
    }

    test('of another version are its own', () async {
      final ctx = TestContext();
      final own = (newItem('e1')['MediaSources']! as List<Map<String, Object?>>).single;
      ctx.server.answers
        ..['GET /Items/e1'] = {
          ...newItem('e1'),
          'MediaSources': [
            own,
            {...own, 'Id': 'v2'},
          ],
        }
        ..['GET /Items/v2'] = {...newItem('v2'), 'Chapters': chapters};

      await ctx.sut.play(BaseItemDto(newItem('e1')), tracks: const TrackChoice(sourceId: 'v2'));
      await pumpEventQueue();

      expect(ctx.sut.chapters.value.first.picture?.itemId, 'v2');
    });

    test('are not asked for while the video is still being recorded', () async {
      final ctx = TestContext();
      final own = {...(newItem('e1')['MediaSources']! as List<Map<String, Object?>>).single, 'IsInfiniteStream': true};
      ctx.server.answers
        ..['GET /Items/e1'] = {
          ...newItem('e1', type: 'Recording'),
          'MediaSources': [
            own,
            {...own, 'Id': 'v2', 'IsInfiniteStream': false},
          ],
        }
        ..['POST /Items/e1/PlaybackInfo'] = {
          'PlaySessionId': 'e1',
          'MediaSources': [
            {...own, 'Id': 'stream', 'LiveStreamId': 'stream'},
          ],
        };

      await ctx.sut.play(BaseItemDto(newItem('e1')));

      expect(ctx.sut.playback.state.value.source?.id, 'stream');
      expect(ctx.server.to('/Items/stream'), isEmpty);
    });
  });

  test('says so when this person may not play anything', () async {
    final ctx = TestContext();
    ctx.server.answers['GET /Users/Me'] = {
      'Id': 'u1',
      'Policy': {'EnableMediaPlayback': false},
    };
    await ctx.profile.load();

    await ctx.sut.play(BaseItemDto(newItem('e1')));

    expect(ctx.phase, QueuePhase.failed);
    expect(ctx.sut.state.value.failure, isA<PlaybackNotAllowed>());
    expect(ctx.player.sessions, isEmpty);
  });
}
