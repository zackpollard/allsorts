import 'dart:async';

import 'package:client/components/hand_button.dart';
import 'package:client/components/line_mouse.dart';
import 'package:client/components/playing_strip.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/remote/control_screen.dart';
import 'package:client/screens/remote/control_timeline.dart';
import 'package:client/screens/remote/device_strip.dart';
import 'package:client/screens/remote/hand_pad.dart';
import 'package:client/screens/remote/hand_remote.dart';
import 'package:client/screens/remote/volume_line.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'live_tv_server.dart';
import 'music_server.dart';
import 'other_device.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

/// What a second copy of this app says it can do.
final _ours = [for (final command in RemoteCommands.supported) command.value];

/// As little as a Chromecast can do.
const _least = ['SetVolume', 'Mute', 'Unmute'];

void main() {
  final strip = find.byType(DeviceStrip);

  Map<String, Object?> newTv({Map<String, Object?>? item, List<String>? commands}) =>
      newDevice(item: item ?? newPlayingFilm(3), commands: commands ?? _ours);

  Map<String, Object?> answersWith(List<Object> devices) => {
    'GET /Sessions': devices,
    'POST /Sessions/s2/Playing': 204,
    for (final command in ['Pause', 'Unpause', 'Stop', 'Seek', 'NextTrack', 'PreviousTrack'])
      'POST /Sessions/s2/Playing/$command': 204,
    'POST /Sessions/s2/Command': 204,
    'GET /Items/m3': newFilm(3),
    'POST /Items/m3/PlaybackInfo': {'PlaySessionId': 'p3', 'MediaSources': newFilm(3)['MediaSources']},
  };

  /// A phone of somebody whose TV plays.
  Future<TestContext> newContext(
    WidgetTester tester, {
    Map<String, Object?>? tv,
    Size phone = _phone,
    EdgeInsets edges = _edges,
    double textScale = 1,
  }) async {
    final ctx = TestContext(tester, answersWith([tv ?? newTv()]));
    await ctx.start(phone: phone, edges: edges, textScale: textScale);
    return ctx;
  }

  Future<void> say(TestContext ctx, List<Map<String, Object?>> devices) async {
    ctx.server.answers['GET /Sessions'] = devices;
    ctx.socket.emit(SessionMessageType.sessions, devices);
    await ctx.settle();
  }

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  Finder button(String label) => find.bySemanticsLabel(label).hitTestable();

  Future<TestContext> control(
    WidgetTester tester, {
    Map<String, Object?>? tv,
    Size phone = _phone,
    EdgeInsets edges = _edges,
    double textScale = 1,
  }) async {
    final ctx = await newContext(tester, tv: tv, phone: phone, edges: edges, textScale: textScale);
    await tap(ctx, find.text('Bedroom'));
    expect(find.byType(ControlScreen), findsOneWidget);
    return ctx;
  }

  List<Map<String, Object?>> commandsTo(TestContext ctx) => [
    for (final request in ctx.server.to('/Sessions/s2/Command')) request.body! as Map<String, Object?>,
  ];

  Iterable<Object?> namesTo(TestContext ctx) => commandsTo(ctx).map((command) => command['Name']);

  Iterable<Object?> wishes(TestContext ctx) =>
      ctx.socket.sent.cast<Map<String, Object?>>().map((message) => message['MessageType']);

  group('a TV of the same person', () {
    testWidgets('is at the lower edge while it plays, and goes when it stops', (tester) async {
      final ctx = await newContext(tester);

      expect(strip, findsOneWidget);
      expect(find.text('Bedroom'), findsOneWidget);
      expect(find.textContaining('Film 3 · '), findsOneWidget);
      final asked = ctx.server.to('/Sessions').length;

      await say(ctx, [newDevice()]);
      await ctx.settle(remoteGapLimit);
      expect(strip, findsNothing);
      expect(ctx.server.to('/Sessions'), hasLength(asked), reason: 'the server says it by itself');
      await ctx.finish();
    });

    testWidgets('is paused from there, while what is played next still plays here', (tester) async {
      final ctx = await newContext(tester);

      await tap(ctx, find.descendant(of: strip, matching: find.bySemanticsLabel(t('pause'))));
      expect(ctx.server.to('/Sessions/s2/Playing/Pause'), hasLength(1));
      expect(find.descendant(of: strip, matching: find.bySemanticsLabel(t('play'))), findsOneWidget);

      await ctx.session.player.play(BaseItemDto(newFilm(3)));
      await ctx.settle();
      expect(ctx.server.to('/Sessions/s2/Playing'), isEmpty);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('gives way to the music that plays here', (tester) async {
      final ctx = TestContext(tester, {
        ...MusicServer().all(),
        ...answersWith([newTv()]),
      });
      await ctx.start(phone: _phone, edges: _edges);
      expect(strip, findsOneWidget);

      await ctx.playSongs(2);
      await ctx.back();

      expect(strip, findsNothing);
      expect(find.descendant(of: find.byType(PlayingStrip), matching: find.text('Song 1')), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is of no interest to a TV or to a wide window', (tester) async {
      for (final window in [null, const Size(1280, 800)]) {
        final ctx = TestContext(tester, answersWith([newTv()]));
        await ctx.start(window: window);

        expect(strip, findsNothing);
        expect(ctx.server.to('/Sessions'), isEmpty);
        expect(wishes(ctx), isNot(contains('SessionsStart')));
        await ctx.finish();
      }
    });

    testWidgets('is not asked after while nobody sees the app', (tester) async {
      final ctx = await newContext(tester);
      expect(wishes(ctx).where((wish) => '$wish'.startsWith('Sessions')), ['SessionsStart']);

      hideApp(tester);
      await ctx.settle();
      expect(wishes(ctx).where((wish) => '$wish'.startsWith('Sessions')).last, 'SessionsStop');

      showApp(tester);
      await ctx.settle();
      expect(strip, findsOneWidget);
      await ctx.finish();
    });

    testWidgets('that was chosen is there with nothing on as well', (tester) async {
      final ctx = await newContext(tester, tv: newDevice());
      expect(strip, findsNothing);

      await ctx.session.devices.choose(SessionInfoDto(newDevice()));
      await ctx.settle();

      expect(strip, findsOneWidget);
      expect(find.text(t('device_idle')), findsOneWidget);
      await ctx.finish();
    });
  });

  group('the remote in the hand', () {
    for (final (name, phone, edges) in [
      ('a phone', _phone, _edges),
      ('a small phone', const Size(360, 640), const EdgeInsets.symmetric(vertical: 24)),
      ('a phone on its side', const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21)),
      ('a small phone on its side', const Size(640, 360), const EdgeInsets.only(bottom: 24)),
      ('a tablet', const Size(820, 1180), const EdgeInsets.symmetric(vertical: 24)),
      ('a tablet on its side', const Size(1180, 820), const EdgeInsets.symmetric(vertical: 24)),
    ]) {
      for (final (textScale, commands, what) in [
        for (final textScale in [1.0, 1.3, 2.0]) ...[
          (textScale, _ours, 'everything'),
          (textScale, _least, 'a device without arrows'),
        ],
      ]) {
        testWidgets('has room for $what on $name with texts at $textScale', (tester) async {
          await TestContext.loadRealText();
          final tv = newTv(commands: commands);
          final ctx = await control(tester, tv: tv, phone: phone, edges: edges, textScale: textScale);

          expectTargets(tester);
          if (textScale < 2) {
            final device = phone.shortestSide < 600 ? 'phone' : 'tablet';
            expect(find.bySemanticsLabel('Continue on this $device').hitTestable(), findsOne);
            expect(find.textContaining('Continue').hitTestable(), findsOne);
            expect(button(t('volume_up')), findsOne);
            expect(find.byIcon(AppIcons.more).hitTestable(), findsOne);
            final page = find.descendant(
              of: find.descendant(of: find.byType(HandRemote), matching: find.byType(SingleChildScrollView)).first,
              matching: find.byType(Scrollable),
            );
            expect(tester.state<ScrollableState>(page.first).position.maxScrollExtent, 0);
          }
          await ctx.finish();
        });
      }
    }

    testWidgets('sends its arrows, Back and Home', (tester) async {
      final ctx = await control(tester);

      for (final label in ['Up', 'Left', 'OK', 'Right', 'Down']) {
        await tap(ctx, button(label));
      }
      await tap(ctx, find.descendant(of: find.byType(HandPad), matching: find.bySemanticsLabel(t('back'))));
      await tap(ctx, find.descendant(of: find.byType(HandPad), matching: find.bySemanticsLabel(t('remote_home'))));

      expect(namesTo(ctx), ['MoveUp', 'MoveLeft', 'Select', 'MoveRight', 'MoveDown', 'Back', 'GoHome']);
      expect(find.byType(ControlScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('goes on with an arrow that is held, until it is let go', (tester) async {
      final ctx = await control(tester);

      final finger = await ctx.fingers.touch(tester.getCenter(button('Down')));
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await finger.up();
      final sent = commandsTo(ctx).length;
      expect(sent, greaterThanOrEqualTo(4));

      await ctx.settle();
      expect(commandsTo(ctx), hasLength(sent));
      await ctx.finish();
    });

    testWidgets('pauses, skips by the lengths of this person and jumps along the line', (tester) async {
      final ctx = await control(tester);

      await tap(ctx, button(t('pause')));
      expect(ctx.server.to('/Sessions/s2/Playing/Pause'), hasLength(1));
      await tap(ctx, button(t('skip_forward')));
      final skipped = ctx.server.to('/Sessions/s2/Playing/Seek').single.uri.queryParameters['seekPositionTicks'];
      expect(int.parse(skipped!), const Duration(minutes: 10, seconds: 30).inTicks);

      final line = tester.getRect(find.descendant(of: find.byType(ControlTimeline), matching: find.byType(LineMouse)));
      await ctx.fingers.pull(line.centerLeft + const Offset(20, 0), line.center);
      await ctx.settle();
      final place = ctx.server.to('/Sessions/s2/Playing/Seek').last.uri.queryParameters['seekPositionTicks'];
      final length = BaseItemDto(newPlayingFilm(3)).runtime!;
      expect(int.parse(place!) / length.inTicks, closeTo(0.5, 0.01));
      await ctx.finish();
    });

    testWidgets('a screen reader hears where it is, and goes along the line in steps', (tester) async {
      final semantics = tester.ensureSemantics();
      final ctx = await control(tester);

      final line = find.semantics.byLabel('Place in the video');
      expect(line.evaluate().single.value, '10:00');
      expect(line.evaluate().single.increasedValue, '10:30');
      tester.semantics.increase(line);
      await ctx.settle(const Duration(seconds: 2));

      final place = ctx.server.to('/Sessions/s2/Playing/Seek').single.uri.queryParameters['seekPositionTicks'];
      expect(int.parse(place!), const Duration(minutes: 10, seconds: 30).inTicks);
      semantics.dispose();
      await ctx.finish();
    });

    testWidgets('writes what is typed into the field there at once', (tester) async {
      final ctx = await control(tester);

      await tap(ctx, find.text('Type'));
      tester.testTextInput.enterText('Har');
      await ctx.settle();
      tester.testTextInput.enterText('Harbour');
      await ctx.settle();

      final typed = [
        for (final command in commandsTo(ctx))
          if (command['Name'] == 'SendString') (command['Arguments']! as Map<String, Object?>)['String'],
      ];
      expect(typed, ['Har', 'Harbour']);
      await ctx.finish();
    });

    testWidgets('writes the last of it also when the field is gone before the TV has answered', (tester) async {
      final ctx = await control(tester);
      final answer = Completer<Object?>();
      final typed = <Object?>[];
      ctx.server.answers['POST /Sessions/s2/Command'] = (ApiRequest request) {
        typed.add(((request.body! as Map<String, Object?>)['Arguments']! as Map<String, Object?>)['String']);
        return typed.length == 1 ? answer.future : 204;
      };

      await tap(ctx, find.text('Type'));
      for (final text in ['b', 'bat', 'batman']) {
        tester.testTextInput.enterText(text);
        await ctx.settle();
      }
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await ctx.settle();
      await ctx.settle();
      expect(find.text(t('remote_type')), findsNothing);
      expect(typed, ['b']);

      answer.complete(204);
      await ctx.settle();
      expect(typed, ['b', 'batman']);
      await ctx.finish();
    });

    testWidgets('offers no guide where there is no live TV', (tester) async {
      final ctx = await control(tester);

      expect(find.text('Type'), findsOneWidget);
      expect(find.text('Number'), findsNothing);
      expect(find.text(t('guide')), findsNothing);
      await ctx.finish();
    });

    testWidgets('asks and hears nothing while nobody sees it, and is up to date again after that', (tester) async {
      final ctx = await control(tester);
      final asked = ctx.server.to('/Sessions').length;

      hideApp(tester);
      await ctx.settle(const Duration(seconds: 30));
      expect(ctx.server.to('/Sessions'), hasLength(asked));
      expect(wishes(ctx).where((wish) => '$wish'.startsWith('Sessions')).last, 'SessionsStop');

      ctx.server.answers['GET /Sessions'] = [newTv(item: newPlayingFilm(4))];
      showApp(tester);
      await ctx.settle();
      expect(find.byType(ControlScreen), findsOneWidget);
      expect(find.text('Film 4'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('goes to a channel by its number, and to the guide', (tester) async {
      final ctx = LiveTvServer(tester, answers: answersWith([newTv()])).context;
      await ctx.start(phone: _phone, edges: _edges);
      await tap(ctx, find.text('Bedroom'));

      await tap(ctx, find.text(t('guide')));
      expect(namesTo(ctx), ['Guide']);

      await tap(ctx, find.text('Number'));
      await tap(ctx, find.text('5').hitTestable());
      await ctx.settle(const Duration(seconds: 5));

      expect(ctx.server.to('/Sessions/s2/Playing').single.uri.queryParameters['itemIds'], 'c5');
      expect(ctx.session.devices.current.value, isNull);
      expect(find.byType(ControlScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('goes on here from the same place, and stops there', (tester) async {
      final ctx = await control(tester);
      await say(ctx, [newTv()]);

      await tap(ctx, find.text('Continue on this phone'));
      await ctx.settle();

      expect(ctx.server.to('/Sessions/s2/Playing/Stop'), hasLength(1));
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(find.byType(ControlScreen, skipOffstage: false), findsNothing);
      expect(ctx.session.player.playback.position.value, greaterThanOrEqualTo(const Duration(minutes: 10)));
      await ctx.finish();
    });

    testWidgets('takes a channel over as it is now', (tester) async {
      final live = LiveTvServer(tester, answers: answersWith([newTv(item: newChannel(5))]));
      final ctx = live.context;
      await ctx.start(phone: _phone, edges: _edges);
      await tap(ctx, find.text('Bedroom'));
      expect(find.descendant(of: find.byType(ControlScreen), matching: find.byType(ControlTimeline)), findsNothing);

      await tap(ctx, find.text('Continue on this phone'));
      await ctx.settle();

      expect(ctx.server.to('/Sessions/s2/Playing/Stop'), hasLength(1));
      expect(ctx.session.player.state.value.item?.id, 'c5');
      expect(ctx.session.player.playback.state.value.isLive, isTrue);
      await ctx.finish();
    });

    testWidgets('stays with nothing on there, and goes with the device', (tester) async {
      final ctx = await control(tester);

      await say(ctx, [newDevice(commands: _ours)]);
      await ctx.settle(remoteGapLimit);
      expect(find.text(t('device_idle')), findsOneWidget);
      expect(find.byType(HandPad), findsOneWidget);
      expect(find.text('Continue on this phone'), findsNothing);

      await say(ctx, []);
      await ctx.settle(remoteAbsenceLimit + remoteLookInterval * 2);
      expect(find.byType(ControlScreen), findsNothing);
      expect(find.text(t('device_gone', {'name': 'Bedroom'})), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has a way to leave a device only once that is chosen', (tester) async {
      final ctx = await control(tester);
      expect(find.bySemanticsLabel(t('disconnect')), findsNothing);

      await ctx.session.devices.choose(SessionInfoDto(newTv()));
      await ctx.settle();
      expect(find.byType(ControlScreen), findsOneWidget);
      await tap(ctx, button(t('disconnect')));

      expect(ctx.session.devices.current.value, isNull);
      expect(find.byType(ControlScreen), findsNothing);
      expect(strip, findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leaves out what a device does not know', (tester) async {
      final ctx = await control(tester, tv: newTv(commands: _least));

      expect(find.byType(HandPad), findsNothing);
      for (final label in ['Type', 'Number', 'Guide']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.text('More'), findsOneWidget);
      expect(find.byType(VolumeLine), findsOneWidget);
      expect(find.text('Continue on this phone'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has the episode after this one also when nobody knows what comes', (tester) async {
      final ctx = await control(tester, tv: newTv(item: {...newPlayingFilm(3), 'Type': 'Episode'}));

      await tap(ctx, find.text('More'));
      expect(find.text(t('queue')), findsNothing);
      await tap(ctx, find.text(t('next')));

      expect(ctx.server.to('/Sessions/s2/Playing/NextTrack'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('does not say that something comes after a film', (tester) async {
      final ctx = await control(tester);

      await tap(ctx, find.text('More'));

      expect(find.text(t('stop')), findsOneWidget);
      expect(find.text(t('next')), findsNothing);
      await ctx.finish();
    });

    testWidgets('has the buttons of a song for one', (tester) async {
      final ctx = await control(tester, tv: newTv(item: newSong(3)));

      await tap(ctx, button(t('next')));
      expect(ctx.server.to('/Sessions/s2/Playing/NextTrack'), hasLength(1));
      await tap(ctx, button('Shuffle, Off'));
      expect(namesTo(ctx), ['SetShuffleQueue']);
      expect(find.bySemanticsLabel(t('skip_back')), findsNothing);
      await ctx.finish();
    });

    testWidgets('goes along with a keyboard too', (tester) async {
      final ctx = await control(tester);
      ctx.services.hands!.useKeys();

      await ctx.press([up, select]);
      expect(find.text(t('remote_type')), findsOneWidget);
      await ctx.finish();
    });
  });

  group('how loud it is there', () {
    List<Object?> levels(TestContext ctx) => [
      for (final command in commandsTo(ctx))
        if (command['Name'] == 'SetVolume') (command['Arguments']! as Map<String, Object?>)['Volume'],
    ];

    testWidgets('goes along with a finger, but not faster than the device', (tester) async {
      final ctx = await control(tester);

      final line = tester.getRect(find.descendant(of: find.byType(VolumeLine), matching: find.byType(LineMouse)));
      await ctx.fingers.pull(line.centerLeft + const Offset(2, 0), line.centerRight - const Offset(1, 0));
      await ctx.settle();

      expect(levels(ctx).last, '100');
      expect(levels(ctx).length, lessThan(5));
      await ctx.finish();
    });

    testWidgets('goes by the keys of the phone on this page, and on no other', (tester) async {
      final ctx = await newContext(tester);
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp), isFalse);
      expect(commandsTo(ctx), isEmpty);

      await tap(ctx, find.text('Bedroom'));
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp), isTrue);
      await ctx.settle();
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown), isTrue);
      await ctx.settle();
      expect(levels(ctx), ['55', '50']);

      await tap(ctx, find.text('More'));
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp), isFalse);
      await ctx.finish();
    });

    testWidgets('is left to the phone where that keeps its keys', (tester) async {
      final ctx = await control(tester);
      ctx.platform.screenCare!.volume = null;

      expect(await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp), isFalse);
      expect(commandsTo(ctx), isEmpty);
      await ctx.finish();
    });

    testWidgets('goes by steps on the pad where a page has no room for its line', (tester) async {
      await TestContext.loadRealText();
      final ctx = await control(
        tester,
        tv: newDevice(item: newPlayingFilm(3), play: {'IsMuted': true}, commands: _ours),
        phone: const Size(844, 390),
        edges: const EdgeInsets.fromLTRB(59, 0, 59, 21),
        textScale: 1.3,
      );
      Finder onPad(String label) => find.descendant(of: find.byType(HandPad), matching: find.bySemanticsLabel(label));
      expect(find.byType(VolumeLine), findsNothing);

      await tap(ctx, onPad(t('unmute')));
      await tap(ctx, onPad(t('volume_up')));
      await tap(ctx, onPad(t('volume_down')));

      expect(namesTo(ctx), ['Unmute', 'SetVolume', 'SetVolume']);
      expect(levels(ctx), ['55', '50']);
      await ctx.finish();
    });

    testWidgets('can be brought back from none', (tester) async {
      final ctx = await control(
        tester,
        tv: newDevice(item: newPlayingFilm(3), play: {'IsMuted': true}, commands: _ours),
      );

      await tap(ctx, button(t('unmute')));

      expect(namesTo(ctx), ['Unmute']);
      expect(find.bySemanticsLabel(t('volume_down')), findsOneWidget);
      expect(find.byType(HandButton), findsWidgets);
      await ctx.finish();
    });
  });
}
