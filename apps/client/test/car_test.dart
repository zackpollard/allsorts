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

const _length = Duration(minutes: 90);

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
});

/// On the screen of a car with Android built in, which hides the app by itself while it drives.
extension on TestContext {
  Future<void> startInCar([CarState car = CarState.parked]) async {
    platform
      ..takeInHand(const Size(1408, 792))
      ..whileHidden = WhileHidden.music
      ..car = Observable(car);
    await start();
  }

  Future<void> drive() async {
    platform.car!.value = CarState.driving;
    hideApp(tester);
    await settle();
  }

  Future<void> park() async {
    platform.car!.value = CarState.parked;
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

    ctx.platform.car!.value = CarState.driving;
    await ctx.settle();

    expect(find.text('Allsorts is back on this screen once you have parked'), findsOneWidget);
    expect(_video, findsNothing);
    expect(_listening, findsNothing);
    expect(find.byType(NowPlayingScreen, skipOffstage: false), findsOneWidget);
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, false));

    ctx.platform.car!.value = CarState.parked;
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
    ctx.platform.car!.value = CarState.driving;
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

    ctx.platform.car!.value = CarState.parked;
    await ctx.settle();
    expect(_video, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('parked behind another app, the picture waits until somebody looks', (tester) async {
    final ctx = _newContext(tester);
    await ctx.startInCar();
    await ctx.play(_film);
    await ctx.drive();

    ctx.platform.car!.value = CarState.parked;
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

    ctx.platform.car!.value = CarState.driving;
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

    ctx.platform.car!.value = CarState.parked;
    await ctx.settle();
    expect(_listening, findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.movie));
    await ctx.settle();

    expect(_video, findsOneWidget);
    expect((ctx.phase, ctx.session.player.hasVideo), (PlaybackPhase.playing, true));
    await ctx.finish();
  });

  test('the car says what it does, and when that changes', () async {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    const channel = MethodChannel('client/car');
    messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'describe' ? 'unknown' : null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final sut = await AndroidCar.look();
    expect(sut.state.value, CarState.unknown);

    await messenger.handlePlatformMessage(
      'client/car',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('change', 'driving')),
      (_) {},
    );

    expect(sut.state.value, CarState.driving);
  });
}
