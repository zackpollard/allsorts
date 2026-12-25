import 'dart:async';

import 'package:client/platform/platform.dart';
import 'package:client/screens/people_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _length = Duration(minutes: 5);
const _place = Duration(minutes: 2);

Map<String, Object?> _newTitle({required bool isMusic}) => {
  'Id': 'title',
  'Name': 'Night drive',
  'Type': isMusic ? 'Audio' : 'Movie',
  'MediaType': isMusic ? 'Audio' : 'Video',
  'RunTimeTicks': _length.inTicks,
  'MediaSources': [
    {
      'Id': 'title',
      'Container': 'mkv',
      'RunTimeTicks': _length.inTicks,
      'SupportsDirectPlay': true,
      'MediaStreams': [
        if (!isMusic) {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
        {'Type': 'Audio', 'Index': 1, 'Codec': 'aac'},
      ],
    },
  ],
};

void main() {
  for (final (goesOn, isMusic, plays) in [
    (WhileHidden.nothing, false, false),
    (WhileHidden.nothing, true, false),
    (WhileHidden.music, false, false),
    (WhileHidden.music, true, true),
    (WhileHidden.everything, false, true),
    (WhileHidden.everything, true, true),
  ]) {
    testWidgets('${isMusic ? 'a song' : 'a film'} ${plays ? 'plays on' : 'stops'} where ${goesOn.name} goes on', (
      tester,
    ) async {
      final title = _newTitle(isMusic: isMusic);
      final ctx = TestContext(tester, {
        'POST /Items/title/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': title['MediaSources']},
      });
      ctx.platform.whileHidden = goesOn;
      await ctx.start();
      await ctx.play(title);
      await ctx.settle();

      hideApp(tester);
      await ctx.settle();

      expect(ctx.session.player.playback.state.value.phase == PlaybackPhase.playing, plays);
      expect(ctx.socket.isOpen, plays);
      showApp(tester);
      await ctx.finish();
    });
  }

  testWidgets('a film that went on after a while away is followed again', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.play(newFilm(1));
    hideApp(tester);
    await ctx.settle();
    showApp(tester);
    await ctx.settle();
    await ctx.session.player.unpause();
    ctx.server.requests.clear();

    await ctx.settle(const Duration(seconds: 30));

    expect(ctx.server.requests.map((request) => request.uri.path), contains('/Sessions/Playing/Progress'));
    await ctx.finish();
  });

  /// What an app has kept that was left during a film.
  Future<Map<String, String>> leaveFilm(WidgetTester tester, {required bool? isComingBack}) async {
    final ctx = TestContext(tester, const {})..platform.isComingBack = isComingBack;
    await ctx.start();
    await ctx.play(newFilm(1), from: _place);
    hideApp(tester);
    await ctx.settle();
    final kept = {...ctx.platform.store.values};
    showApp(tester);
    await ctx.finish();
    return kept;
  }

  for (final (isComingBack, what) in [
    (true, 'is back where it was, paused, when the device ended the app'),
    (false, 'is not back after someone closed the app'),
  ]) {
    testWidgets('a film $what', (tester) async {
      final kept = await leaveFilm(tester, isComingBack: false);
      final ctx = TestContext(tester, {
        'GET /Items': {
          'Items': [newFilm(1)],
        },
        'GET /Items/${newFilm(1)['Id']}': newFilm(1),
      })..platform.isComingBack = isComingBack;
      ctx.platform.store.values.addAll(kept);

      await ctx.start();
      await ctx.settle();

      expect(find.byType(PlayerScreen), isComingBack ? findsOneWidget : findsNothing);
      if (isComingBack) {
        expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
        expect(ctx.session.player.playback.position.value, _place);
      }
      expect(ctx.platform.store.values, isNot(contains('left_halfway')));
      await ctx.finish();
    });
  }

  for (final (isComingBack, what) in [(null, 'nothing'), (false, 'the film')]) {
    testWidgets('$what is kept where the device says $isComingBack', (tester) async {
      final kept = await leaveFilm(tester, isComingBack: isComingBack);

      expect(kept.containsKey('left_halfway'), isComingBack != null);
    });
  }

  for (final (goesOn, isAsked) in [(WhileHidden.everything, false), (WhileHidden.music, true)]) {
    testWidgets('whoever has a PIN is ${isAsked ? '' : 'not '}asked for it after ${goesOn.name} went on', (
      tester,
    ) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      await ctx.services.accounts.update(ctx.session.account, (known) => known.copyWith(pin: () => '1234'));
      // A computer can close its window long after the start.
      ctx.platform.whileHidden = goesOn;

      hideApp(tester);
      await tester.pump(lockedReturnLimit);
      showApp(tester);
      await ctx.settle();

      expect(find.byType(PeopleScreen), isAsked ? findsOneWidget : findsNothing);
      await ctx.finish();
    });
  }

  group('a window that closes', () {
    /// On a Mac where a film or a song plays. The app still has another window, so Flutter says nothing of all this.
    Future<TestContext> given(WidgetTester tester, {bool isMusic = false}) async {
      final title = _newTitle(isMusic: isMusic);
      final ctx = TestContext(tester, {
        'POST /Items/title/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': title['MediaSources']},
      });
      ctx.platform
        ..setWindow(isThere: true)
        ..sleep = FakeSleep();
      await ctx.start();
      await ctx.play(title);
      await ctx.settle();
      return ctx;
    }

    for (final (isMusic, isCovered) in [(false, false), (false, true), (true, false), (true, true)]) {
      testWidgets('${isMusic ? 'leaves a song on' : 'stops a film'}${isCovered ? ' behind other windows' : ''}', (
        tester,
      ) async {
        final ctx = await given(tester, isMusic: isMusic);
        if (isCovered) {
          hideApp(tester);
          await ctx.settle();
        }
        expect(ctx.session.player.isMoving, isTrue);

        ctx.platform.setWindow(isThere: false);
        await ctx.settle();

        expect(ctx.session.player.isMoving, isMusic);
        expect(ctx.socket.isOpen, isMusic);
        expect(ctx.platform.isScreenKeptOn, isFalse);
        expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(isMusic ? 0 : 1));

        ctx.platform.setWindow(isThere: true);
        await ctx.settle();

        expect(ctx.session.player.isMoving, isMusic);
        expect(ctx.session.player.hasVideo, !isMusic);
        expect(ctx.socket.isOpen, isTrue);
        if (isCovered) {
          showApp(tester);
        }
        await ctx.finish();
      });
    }

    testWidgets('is still gone when another window of the app comes to the front', (tester) async {
      final ctx = await given(tester);
      hideApp(tester);
      ctx.platform.setWindow(isThere: false);
      await ctx.settle();

      showApp(tester);
      await ctx.settle();
      expect(ctx.socket.isOpen, isFalse);

      ctx.platform.setWindow(isThere: true);
      await ctx.settle();
      expect(ctx.socket.isOpen, isTrue);
      await ctx.finish();
    });

    testWidgets('has whoever has a PIN asked for it when it is back', (tester) async {
      final ctx = await given(tester);
      await ctx.services.accounts.update(ctx.session.account, (known) => known.copyWith(pin: () => '1234'));

      ctx.platform.setWindow(isThere: false);
      await tester.pump(lockedReturnLimit);
      ctx.platform.setWindow(isThere: true);
      await ctx.settle();

      expect(find.byType(PeopleScreen), findsOneWidget);
      await ctx.finish();
    });

    for (final isMusic in [false, true]) {
      testWidgets('leaves ${isMusic ? 'only music' : 'nothing'} to go on with once the computer is awake', (
        tester,
      ) async {
        final ctx = await given(tester, isMusic: isMusic);
        ctx.platform.setWindow(isThere: false);
        await ctx.settle();
        await ctx.platform.sleep!.fallAsleep();
        await ctx.settle();
        expect(ctx.socket.isOpen, isFalse);

        ctx.platform.sleep!.wakeUp();
        await ctx.settle();

        expect(ctx.socket.isOpen, isMusic);
        expect(ctx.session.player.isMoving, isMusic);

        ctx.platform.setWindow(isThere: true);
        await ctx.settle();
        expect(ctx.socket.isOpen, isTrue);
        await ctx.finish();
      });
    }
  });

  testWidgets('a computer sleeps once the server knows where the film stopped, and it waits there', (tester) async {
    final report = Completer<Object?>();
    final title = _newTitle(isMusic: false);
    final ctx = TestContext(tester, {
      'POST /Items/title/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': title['MediaSources']},
      'POST /Sessions/Playing/Stopped': report,
    });
    ctx.platform.whileHidden = WhileHidden.everything;
    final sleep = ctx.platform.sleep = FakeSleep();
    await ctx.start();
    await ctx.play(title);
    await ctx.settle();

    var isAsleep = false;
    unawaited(sleep.fallAsleep().then((_) => isAsleep = true));
    await ctx.settle();
    expect(isAsleep, isFalse);
    report.complete(null);
    await ctx.settle();

    expect(isAsleep, isTrue);
    expect(ctx.socket.isOpen, isFalse);

    sleep.wakeUp();
    await ctx.settle();

    expect(ctx.socket.isOpen, isTrue);
    expect(ctx.session.player.isMoving, isFalse);
    expect(find.byType(PlayerScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a film has its picture back once a computer that woke up reaches the server', (tester) async {
    final title = _newTitle(isMusic: false);
    final ctx = TestContext(tester, {
      'POST /Items/title/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': title['MediaSources']},
    });
    ctx.platform.whileHidden = WhileHidden.everything;
    final sleep = ctx.platform.sleep = FakeSleep();
    await ctx.start();
    await ctx.play(title, from: _place);
    await ctx.settle();
    await sleep.fallAsleep();
    // Whether the server is there at all is asked first.
    final answer = Completer<Object?>();
    ctx.server.answers['GET /Users/Me'] = answer;
    final sessions = ctx.platform.player.sessions;

    sleep.wakeUp();
    await ctx.settle();
    expect(sessions, hasLength(1));

    answer.complete(const {'Id': 'person'});
    await ctx.settle();

    expect(sessions, hasLength(2));
    expect(sessions.last.log, ['seek ${_place.inSeconds}']);
    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
    await ctx.finish();
  });

  testWidgets('a film has its picture back when the computer woke up before the server knew that it sleeps', (
    tester,
  ) async {
    final report = Completer<Object?>();
    final title = _newTitle(isMusic: false);
    final ctx = TestContext(tester, {
      'POST /Items/title/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': title['MediaSources']},
      'POST /Sessions/Playing/Stopped': report,
    });
    ctx.platform.whileHidden = WhileHidden.everything;
    final sleep = ctx.platform.sleep = FakeSleep();
    await ctx.start();
    await ctx.play(title, from: _place);
    await ctx.settle();
    unawaited(sleep.fallAsleep());
    await ctx.settle();

    sleep.wakeUp();
    await ctx.settle();
    report.complete(null);
    await ctx.settle();

    expect(ctx.platform.player.sessions, hasLength(2));
    expect(ctx.socket.isOpen, isTrue);
    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
    await ctx.finish();
  });

  for (final (what, comeBack) in [
    (
      'its window was away',
      (WidgetTester tester, FakeSleep sleep) {
        hideApp(tester);
        showApp(tester);
      },
    ),
    ('it woke up', (WidgetTester tester, FakeSleep sleep) => sleep.wakeUp()),
  ]) {
    testWidgets('a film is kept once more by a computer that sleeps again after $what', (tester) async {
      final ctx = TestContext(tester, const {})..platform.isComingBack = false;
      ctx.platform.whileHidden = WhileHidden.everything;
      final sleep = ctx.platform.sleep = FakeSleep();
      await ctx.start();
      await ctx.play(newFilm(1), from: _place);
      await sleep.fallAsleep();
      comeBack(tester, sleep);
      await ctx.settle();
      expect(ctx.platform.store.values, isNot(contains('left_halfway')));
      ctx.server.requests.clear();

      await sleep.fallAsleep();

      expect(ctx.platform.store.values, contains('left_halfway'));
      expect(ctx.server.requests.map((request) => request.uri.path), contains('/Sessions/Playing/Stopped'));
      await ctx.finish();
    });
  }

  testWidgets('a computer that wakes up in sight has its line to the server back', (tester) async {
    final ctx = TestContext(tester, const {});
    final sleep = ctx.platform.sleep = FakeSleep();
    ctx.platform.whileHidden = WhileHidden.music;
    await ctx.start();
    await sleep.fallAsleep();
    expect(ctx.socket.isOpen, isFalse);

    sleep.wakeUp();
    await ctx.settle();

    expect(ctx.socket.isOpen, isTrue);
    await ctx.finish();
  });
}
