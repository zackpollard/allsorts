import 'dart:async';

import 'package:client/components/parked_gate.dart';
import 'package:client/icons.dart';
import 'package:client/platform/android/android_car.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

const _length = Duration(minutes: 90);

const _ready = 'Once the car is parked, touch this sign below for the picture';

final Map<String, Object?> _film = {
  'Id': 'f1',
  'Name': 'Night drive',
  'Type': 'Movie',
  'MediaType': 'Video',
  'RunTimeTicks': _length.inTicks,
  'MediaSources': [
    {
      'Id': 'f1',
      'Protocol': 'File',
      'Container': 'mkv',
      'RunTimeTicks': _length.inTicks,
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
        {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'IsDefault': true},
      ],
    },
  ],
};

TestContext _newContext(WidgetTester tester) => TestContext(tester, {
  'POST /Items/f1/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': _film['MediaSources']},
  'POST /Items/s1/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': newSong(1)['MediaSources']},
});

/// On the screen of a car with Android built in, which hides the app by itself while it drives.
extension on TestContext {
  Future<void> startInCar([CarState car = CarState.parked]) async {
    platform
      ..takeInHand(const Size(1408, 792))
      ..whileHidden = WhileHidden.music
      ..car = FakeCar(car);
    await start();
  }

  Future<void> drive() async {
    platform.car!.state.value = CarState.driving;
    hideApp(tester);
    await settle();
  }

  Future<void> park() async {
    platform.car!.state.value = CarState.parked;
    showApp(tester);
    await settle();
  }

  PlaybackPhase get phase => session.player.playback.state.value.phase;
}

Finder get _video => find.byType(PlayerScreen);

Finder get _listening => find.byType(NowPlayingScreen);

void main() {
  testWidgets('a film goes on as sound while the car drives, and has its picture back when it is parked', (
    tester,
  ) async {
    final ctx = _newContext(tester);
    await ctx.startInCar();
    await ctx.play(_film);
    expect(_video, findsOneWidget);

    await ctx.drive();
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

    await ctx.park();
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
    expect(_video, findsOneWidget);
    expect(_listening, findsNothing);
    await ctx.finish();
  });

  testWidgets('a car that leaves the app uncovered while it drives shows none of its pages', (tester) async {
    final ctx = _newContext(tester);
    await ctx.startInCar();
    await ctx.play(_film);

    ctx.platform.car!.state.value = CarState.driving;
    await ctx.settle();

    expect(find.text('Everyfin is back on this screen once you have parked'), findsOneWidget);
    expect(_video, findsNothing);
    expect(_listening, findsNothing);
    expect(find.byType(NowPlayingScreen, skipOffstage: false), findsOneWidget);
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

    ctx.platform.car!.state.value = CarState.parked;
    await ctx.settle();
    expect(find.byType(ParkedGate), findsOneWidget);
    expect(find.textContaining('once you have parked'), findsNothing);
    expect(_video, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('its knob moves nothing under the cover, and its keys for what plays still do', (tester) async {
    final ctx = _newContext(tester);
    await ctx.startInCar();
    await ctx.play(_film);
    ctx.platform.car!.state.value = CarState.driving;
    await ctx.settle();

    await ctx.press([select]);
    expect(ctx.phase, PlaybackPhase.playing);

    await ctx.press([LogicalKeyboardKey.mediaPause]);
    expect(ctx.phase, PlaybackPhase.paused);
    await ctx.finish();
  });

  testWidgets('as long as nobody knows whether the car is parked, a film has no picture', (tester) async {
    final ctx = _newContext(tester);
    await ctx.startInCar(CarState.unknown);

    await ctx.play(_film);
    expect(_video, findsNothing);
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

    ctx.platform.car!.state.value = CarState.parked;
    await ctx.settle();
    expect(_video, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('parked behind another app, the picture waits until somebody looks', (tester) async {
    final ctx = _newContext(tester);
    await ctx.startInCar();
    await ctx.play(_film);
    await ctx.drive();

    ctx.platform.car!.state.value = CarState.parked;
    await ctx.settle();
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

    showApp(tester);
    await ctx.settle();
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
    await ctx.finish();
  });

  testWidgets('a film that was left stays paused when the car drives off, and can be listened to from there', (
    tester,
  ) async {
    final ctx = _newContext(tester);
    await ctx.startInCar();
    await ctx.play(_film);
    hideApp(tester);
    await ctx.settle();

    ctx.platform.car!.state.value = CarState.driving;
    await ctx.settle();
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.paused, false));

    await ctx.session.goOn();
    await ctx.settle();
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

    await ctx.park();
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
    await ctx.finish();
  });

  testWidgets('what was begun for its sound stays that when the car is parked, until somebody wants to watch', (
    tester,
  ) async {
    final ctx = _newContext(tester);
    ctx.server.answers['GET /Items/f1'] = _film;
    await ctx.startInCar(CarState.unknown);
    unawaited(ctx.session.player.playAll([BaseItemDto(_film).asSound]));
    await ctx.settle();
    expect(find.byIcon(AppIcons.movie), findsNothing);

    ctx.platform.car!.state.value = CarState.parked;
    await ctx.settle();
    expect(_listening, findsOneWidget);
    expect(find.text(_ready), findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.movie).last);
    await ctx.settle();

    expect(_video, findsOneWidget);
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
    await ctx.finish();
  });

  group('a phone that brings the app to a car', () {
    const moves = 'The picture comes once the car is parked and the phone has been still for a few seconds';

    Future<TestContext> watch(WidgetTester tester, [CarState car = CarState.parked]) async {
      final ctx = _newContext(tester);
      await ctx.startInCar(car);
      await ctx.play(_film);
      return ctx;
    }

    testWidgets('has the film there as sound until it has been still, and then its picture by itself', (tester) async {
      final ctx = await watch(tester, CarState.away);
      expect(_video, findsOneWidget);

      ctx.platform.car!.state.value = CarState.unknown;
      await ctx.settle();
      ctx.platform.car!.state.value = CarState.moving;
      await ctx.settle();
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));
      expect(find.text(moves), findsOneWidget);

      ctx.platform.car!.state.value = CarState.parked;
      await ctx.settle();
      expect(_video, findsOneWidget);
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
      await ctx.finish();
    });

    testWidgets('has no picture once it moves, says why, and has it back when somebody asks', (tester) async {
      final ctx = await watch(tester);

      ctx.platform.car!.state.value = CarState.moving;
      await ctx.settle();
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));
      expect(find.text(moves), findsOneWidget);
      expect(find.byIcon(AppIcons.movie), findsOneWidget, reason: 'that of the sentence, and no button');

      ctx.platform.car!.state.value = CarState.still;
      await ctx.settle();
      expect(_listening, findsOneWidget);
      expect(find.text(moves), findsNothing);
      expect(ctx.session.player.hasVideo, isFalse, reason: 'the car may wait at a light');
      expect(find.text(_ready), findsOneWidget);

      await tester.tap(find.byIcon(AppIcons.movie).last);
      await ctx.settle();
      expect(_video, findsOneWidget);
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
      await ctx.finish();
    });

    for (final (who, how) in [
      ('the app', (TestContext ctx) => unawaited(ctx.session.player.play(BaseItemDto(_film)))),
      (
        'a group',
        (TestContext ctx) => ctx.session.player
          ..queue.adopt([QueueEntry(id: 'theirs', item: BaseItemDto(_film))], index: 0)
          ..goTo(ctx.session.player.queue.state.value.current),
      ),
    ]) {
      testWidgets('has no picture either with what $who goes on to before somebody asks', (tester) async {
        final ctx = await watch(tester);
        ctx.platform.car!.state.value = CarState.moving;
        await ctx.settle();
        ctx.platform.car!.state.value = CarState.still;
        await ctx.settle();

        how(ctx);
        await ctx.settle();

        expect(ctx.session.player.hasVideo, isFalse);
        expect(_video, findsNothing);
        await ctx.finish();
      });
    }

    testWidgets('has a picture for what was begun for its sound, too, once somebody asks', (tester) async {
      final ctx = _newContext(tester);
      ctx.server.answers['GET /Items/f1'] = _film;
      await ctx.startInCar(CarState.still);
      unawaited(ctx.session.player.playAll([BaseItemDto(_film).asSound]));
      await ctx.settle();

      await tester.tap(find.byIcon(AppIcons.movie).last);
      await ctx.settle();

      expect((_video.evaluate().length, ctx.phase, ctx.session.player.hasVideo), (1, PlaybackPhase.playing, true));
      await ctx.finish();
    });

    testWidgets('says nothing about a picture where a song plays', (tester) async {
      final ctx = _newContext(tester);
      await ctx.startInCar(CarState.moving);
      await ctx.play(newSong(1));

      expect(_listening, findsOneWidget);
      expect(find.text(moves), findsNothing);
      await ctx.finish();
    });

    testWidgets('has the sound go on once the car shows something else, and the picture when it is back', (
      tester,
    ) async {
      final ctx = await watch(tester);

      ctx.platform.car!.state.value = CarState.unknown;
      hideApp(tester);
      await ctx.settle();
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

      showApp(tester);
      ctx.platform.car!.state.value = CarState.moving;
      await ctx.settle();
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

      ctx.platform.car!.state.value = CarState.parked;
      await ctx.settle();
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
      await ctx.finish();
    });

    testWidgets('pauses when the car is gone, and has the film at its place for whoever opens the app', (tester) async {
      final ctx = await watch(tester);
      ctx.platform.car!.state.value = CarState.unknown;
      hideApp(tester);
      await ctx.settle();

      ctx.platform.car!.state.value = CarState.gone;
      await ctx.settle();
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.paused, false));

      showApp(tester);
      await ctx.settle();
      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.paused, true));
      expect(_video, findsOneWidget);
      await ctx.finish();
    });

    for (final before in [CarState.moving, CarState.parked]) {
      testWidgets('pauses when a car that was ${before.name} is gone and Android shows the app on the phone', (
        tester,
      ) async {
        final ctx = await watch(tester);
        ctx.platform.car!.state.value = before;
        await ctx.settle();

        ctx.platform.car!.state.value = CarState.gone;
        await ctx.settle();
        expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.paused, true));

        await ctx.session.goOn();
        await ctx.settle();
        expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
        await ctx.finish();
      });
    }

    testWidgets('goes on with the film on the phone when somebody opens it there', (tester) async {
      final ctx = await watch(tester, CarState.moving);

      ctx.platform.car!.state.value = CarState.away;
      await ctx.settle();

      expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
      await ctx.finish();
    });

    testWidgets('leaves music to the car when that is gone', (tester) async {
      final ctx = _newContext(tester);
      await ctx.startInCar(CarState.moving);
      await ctx.play(newSong(1));
      ctx.platform.car!.state.value = CarState.unknown;
      hideApp(tester);
      await ctx.settle();

      ctx.platform.car!.state.value = CarState.gone;
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('leaves music alone that was never in a car', (tester) async {
      final ctx = _newContext(tester);
      await ctx.startInCar(CarState.away);
      await ctx.play(newSong(1));

      hideApp(tester);
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      await ctx.finish();
    });

    for (final (car, hasButton) in [(CarState.away, true), (CarState.gone, true), (CarState.parked, false)]) {
      testWidgets('has ${hasButton ? 'a' : 'no'} small window while it is ${car.name}', (tester) async {
        final ctx = _newContext(tester);
        ctx.platform.car = FakeCar(car);
        await ctx.start(phone: const Size(540, 960));
        await ctx.play(_film);

        expect(find.byIcon(AppIcons.cast), findsOneWidget);
        expect(find.byIcon(AppIcons.smallWindow), hasButton ? findsOneWidget : findsNothing);
        await ctx.finish();
      });
    }
  });

  test('the car says when something changes', () async {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    final sut = AndroidCar(Observable(CarState.unknown));

    await messenger.handlePlatformMessage(
      'client/car',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('change', 'driving')),
      (_) {},
    );

    expect(sut.state.value, CarState.driving);
  });

  for (final (before, after) in [(CarState.still, CarState.parked), (CarState.moving, CarState.moving)]) {
    test(
      'Android ${before == after ? 'does not hear' : 'hears'} of who asks for a picture while it is ${before.name}',
      () {
        final asked = <String>[];
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('client/car'),
          (call) async => asked.add(call.method),
        );
        final sut = AndroidCar(Observable(before));

        sut.ask();

        expect(sut.state.value, after);
        expect(asked, [if (before != after) 'ask']);
      },
    );
  }
}
