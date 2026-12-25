import 'package:client/components/line_mouse.dart';
import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/play_item.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/remote/control_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart' show newChannel;
import 'music_server.dart';
import 'other_device.dart';
import 'test_mouse.dart';

void main() {
  Future<TestContext> newContext(
    WidgetTester tester, {
    List<Object>? devices,
    Size? window,
    void Function(FakePlatform platform)? begin,
  }) async {
    final ctx = TestContext(tester, {
      'GET /Sessions': devices ?? [newDevice()],
      'POST /Sessions/s2/Playing': 204,
      for (final command in ['Pause', 'Unpause', 'Stop', 'Seek', 'NextTrack', 'PreviousTrack'])
        'POST /Sessions/s2/Playing/$command': 204,
      'POST /Sessions/s2/Command': 204,
      for (var i = 1; i <= 3; i++)
        'GET /Items/m$i': newFilm(
          i,
          extra: {
            'UserData': {'PlaybackPositionTicks': const Duration(minutes: 30).inTicks},
          },
        ),
      'POST /UserFavoriteItems/m3': {'IsFavorite': true},
    });
    begin?.call(ctx.platform);
    await ctx.start(window: window);
    return ctx;
  }

  Future<void> say(TestContext ctx, Map<String, Object?> device) async {
    ctx.server.answers['GET /Sessions'] = [device];
    ctx.socket.emit(SessionMessageType.sessions, [device]);
    await ctx.settle();
  }

  /// Goes down to an entry of the open menu.
  Future<void> pick(TestContext ctx, String label) =>
      ctx.press([...List.filled(ctx.choices.indexOf(label), down), select]);

  /// From the first screen into the list of devices, and the first one there.
  Future<void> choose(TestContext ctx) async {
    await ctx.press([up, left, left, select]);
    await pick(ctx, 'Play on another device');
    await ctx.press([down, select]);
  }

  /// The controls of a device that plays a film.
  Future<void> control(TestContext ctx, {List<String> commands = otherCommands}) async {
    final playing = newDevice(item: newPlayingFilm(3), commands: commands);
    ctx.server.answers['GET /Sessions'] = [playing];
    await choose(ctx);
    await say(ctx, playing);
    expect(find.byType(ControlScreen), findsOneWidget);
  }

  List<Object?> commandsTo(TestContext ctx) => [
    for (final request in ctx.server.to('/Sessions/s2/Command')) request.body,
  ];

  Iterable<String> ordersTo(TestContext ctx) => ctx.server.requests
      .where((request) => request.uri.path.startsWith('/Sessions/s2/Playing/'))
      .map((request) => request.uri.pathSegments.last);

  testWidgets('what someone plays goes to the device they chose, and the screen becomes its controls', (tester) async {
    final ctx = await newContext(tester);

    await choose(ctx);
    expect(find.text('What you play now goes to Bedroom'), findsOneWidget);
    await ctx.press([down, select]);
    await ctx.press([select]);

    final sent = ctx.server.to('/Sessions/s2/Playing').single.uri.queryParametersAll;
    expect(sent['playCommand'], ['PlayNow']);
    expect(sent['itemIds'], ['m1']);
    expect(find.byType(ControlScreen), findsOneWidget);
    expect(find.text('Film 1'), findsWidgets);
    expect(ctx.platform.player.sessions, isEmpty);

    await ctx.back();
    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('says what to do when no other device is there', (tester) async {
    final ctx = await newContext(tester, devices: const []);

    await ctx.press([up, left, left, select]);
    await ctx.press([select]);
    expect(find.textContaining('No other device can play anything right now.'), findsOneWidget);
    await ctx.press([select]);

    expect(find.text('This TV'), findsNothing);
    await ctx.finish();
  });

  testWidgets('a device appears in the list while it is open', (tester) async {
    final ctx = await newContext(tester, devices: const []);
    await ctx.press([up, left, left, select]);
    await ctx.press([select]);

    ctx.server.answers['GET /Sessions'] = [newDevice(item: newPlayingFilm(3))];
    await ctx.settle(const Duration(seconds: 6));

    expect(find.text('Bedroom'), findsOneWidget);
    expect(find.text('Jellyfin Web  ·  Film 3'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('one title is sent from its menu', (tester) async {
    final ctx = await newContext(tester);
    await ctx.hold(select);
    await pick(ctx, 'Play on another device');
    await ctx.press([down, select]);

    final sent = ctx.server.to('/Sessions/s2/Playing').single.uri.queryParametersAll;
    expect(sent['itemIds'], ['m1']);
    expect(sent['startPositionTicks'], ['${const Duration(minutes: 30).inTicks}']);
    expect(find.byType(ControlScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('music moves there from its menu with the queue and its place', (tester) async {
    final ctx = await newContext(tester);
    ctx.server.answers.addAll(MusicServer().all());
    await ctx.playSongs(3, start: 1);
    await ctx.playUntil(const Duration(seconds: 70));

    await ctx.press([right, right, right, right, select]);
    await ctx.choose('Play on another device');
    await ctx.press([down, select]);

    final sent = ctx.server.to('/Sessions/s2/Playing').single.uri.queryParametersAll;
    expect(sent['itemIds'], ['s1', 's2', 's3']);
    expect(sent['startIndex'], ['1']);
    expect(sent['startPositionTicks'], ['${const Duration(seconds: 70).inTicks}']);
    expect(ctx.session.music.song.value, isNull);
    expect(find.byType(ControlScreen), findsOneWidget);
    await ctx.finish();
  });

  for (final (what, window) in [('a chosen device', null), ('what plays elsewhere', const Size(560, 800))]) {
    testWidgets('$what is heard of again after a computer has slept in sight', (tester) async {
      final sleep = FakeSleep();
      final ctx = await newContext(
        tester,
        devices: [newDevice(item: newPlayingFilm(1))],
        window: window ?? const Size(1280, 800),
        begin: (platform) => platform
          ..whileHidden = WhileHidden.everything
          ..sleep = sleep,
      );
      final film = SessionInfoDto(newDevice(item: newPlayingFilm(1)));
      window == null ? await ctx.session.devices.choose(film) : null;
      await ctx.settle();
      expect(ctx.session.devices.controlled!.item!.id, 'm1');

      await sleep.fallAsleep();
      await ctx.settle();
      final asked = ctx.server.to('/Sessions').length;
      await ctx.settle(const Duration(seconds: 10));
      expect(ctx.server.to('/Sessions'), hasLength(asked));

      ctx.server.answers['GET /Sessions'] = [newDevice(item: newPlayingFilm(2))];
      sleep.wakeUp();
      await ctx.settle(const Duration(seconds: 3));

      expect(ctx.session.devices.controlled!.item!.id, 'm2');
      await ctx.finish();
    });
  }

  testWidgets('what plays here moves there, and back again', (tester) async {
    final ctx = await newContext(tester);
    await ctx.play(newFilm(3), from: const Duration(minutes: 5));
    const place = Duration(minutes: 5, seconds: 2);
    ctx.platform.player.sessions.last.position = place;
    await ctx.settle();

    await tester.tap(find.text('More'));
    await ctx.settle();
    await pick(ctx, 'Play on another device');
    await ctx.press([down, select]);

    final sent = ctx.server.to('/Sessions/s2/Playing').single.uri.queryParametersAll;
    expect(sent['startPositionTicks'], ['${place.inTicks}']);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.byType(ControlScreen), findsOneWidget);

    await say(ctx, newDevice(item: newPlayingFilm(3), play: {'PositionTicks': const Duration(minutes: 20).inTicks}));
    await ctx.press([down, down, down, select]);

    expect(ordersTo(ctx), ['Stop']);
    expect(find.byType(ControlScreen), findsNothing);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(ctx.session.player.playback.position.value.inMinutes, 20);
    await ctx.finish();
  });

  group('the key for play and pause is for the device', () {
    testWidgets('from the page of another film', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);
      await ctx.back();
      await ctx.press([down, select]);
      expect(find.byType(DetailsScreen), findsOneWidget);

      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

      expect(ordersTo(ctx), ['Pause']);
      expect(ctx.server.to('/Sessions/s2/Playing'), isEmpty);
      await ctx.finish();
    });

    testWidgets('from a list of songs', (tester) async {
      final ctx = await newContext(tester);
      ctx.server.answers.addAll(MusicServer().all());
      await control(ctx);
      await ctx.back();
      openItem(tester.element(find.byType(HomeShell)), BaseItemDto(newAlbum(1)));
      await ctx.settle();
      await ctx.press([right, right, right, right, right]);
      expect(focusedSong(tester), 'Song 1');

      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
      expect(ordersTo(ctx), ['Pause']);

      await say(ctx, newDevice());
      await ctx.settle(remoteGapLimit);
      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
      expect(ctx.server.to('/Sessions/s2/Playing').single.uri.queryParametersAll['itemIds'], ['s1', 's2', 's3']);
      await ctx.finish();
    });

    testWidgets('but goes from its channel to the highlighted one', (tester) async {
      final ctx = await newContext(tester);
      await ctx.session.devices.choose(SessionInfoDto(newDevice(item: newChannel(1))));
      final page = tester.element(find.byType(HomeShell));

      expect(playWithKey(page, BaseItemDto(newChannel(1))), isFalse);
      expect(playWithKey(page, BaseItemDto(newFilm(1))), isFalse);
      expect(playWithKey(page, BaseItemDto(newChannel(2))), isTrue);
      await ctx.settle();

      expect(ctx.server.to('/Sessions/s2/Playing').single.uri.queryParametersAll['itemIds'], ['c2']);
      await ctx.finish();
    });
  });

  group('the controls', () {
    testWidgets('pause and move along with the arrows and OK', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);
      expect(find.text('Film 3'), findsWidgets);
      expect(find.textContaining('10:0'), findsOneWidget);

      await ctx.press([select]);
      await ctx.press([right, right]);

      expect(ordersTo(ctx), ['Pause', 'Seek']);
      final place = int.parse(
        ctx.server.to('/Sessions/s2/Playing/Seek').single.uri.queryParameters['seekPositionTicks']!,
      ).ticks;
      expect(place.inSeconds, inInclusiveRange(660, 665));

      await ctx.press([down, select]);
      await ctx.press([right, right, right, select]);
      await ctx.press([right, right, select]);
      expect(ordersTo(ctx).skip(2), ['Unpause', 'PreviousTrack', 'Stop']);
      await ctx.finish();
    });

    testWidgets('that are on their way out leave the first screen alone when the device goes away', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);

      await tester.binding.handlePopRoute();
      await tester.pump(routeDuration ~/ 2);
      ctx.session.devices.release();
      await ctx.settle();

      expect(find.byType(ControlScreen), findsNothing);
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('obey the keys of the remote', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);

      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
      await ctx.press([LogicalKeyboardKey.mediaPlay]);
      await ctx.press([LogicalKeyboardKey.mediaFastForward]);

      expect(ordersTo(ctx), ['Pause', 'Unpause', 'Seek']);
      await ctx.finish();
    });

    testWidgets('obey the letters of a keyboard', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);

      await ctx.press([LogicalKeyboardKey.space]);
      await ctx.press([LogicalKeyboardKey.keyL]);

      expect(ordersTo(ctx), ['Pause', 'Seek']);
      await ctx.finish();
    });

    testWidgets('turn the volume there with plus, minus and M', (tester) async {
      final ctx = await newContext(tester, window: const Size(1280, 800));
      await control(ctx);

      await ctx.press([LogicalKeyboardKey.numpadAdd]);
      await ctx.press([LogicalKeyboardKey.minus]);
      await ctx.press([LogicalKeyboardKey.keyM]);

      expect(commandsTo(ctx), [
        {
          'Name': 'SetVolume',
          'Arguments': {'Volume': '55'},
        },
        {
          'Name': 'SetVolume',
          'Arguments': {'Volume': '50'},
        },
        {'Name': 'Mute', 'Arguments': <String, Object?>{}},
      ]);
      await ctx.finish();
    });

    testWidgets('go where a mouse lets go of the line', (tester) async {
      final ctx = await newContext(tester, window: const Size(1280, 800));
      await control(ctx);
      final line = tester.getRect(find.byType(LineMouse));
      final mouse = TestMouse(ctx);

      final hand = await mouse.hold(line.center);
      expect(find.byType(LineLabel), findsOneWidget);
      await hand.moveTo(line.centerRight + const Offset(200, 0));
      await ctx.press([LogicalKeyboardKey.escape]);
      await hand.release();
      expect(ordersTo(ctx), isEmpty);
      await mouse.moveTo(line.center);
      await mouse.press();

      expect(ordersTo(ctx), ['Seek']);
      final ticks = ctx.server.to('/Sessions/s2/Playing/Seek').single.uri.queryParameters['seekPositionTicks'];
      expect(int.parse(ticks!), (newPlayingFilm(3)['RunTimeTicks']! as int) ~/ 2);
      await ctx.finish();
    });

    testWidgets('leave the line alone where the device cannot jump', (tester) async {
      final ctx = await newContext(tester, window: const Size(1280, 800));
      await control(ctx);
      await say(ctx, newDevice(item: newPlayingFilm(3), play: {'CanSeek': false}));

      expect(find.byType(ControlScreen), findsOneWidget);
      expect(find.byType(LineMouse), findsNothing);
      await ctx.finish();
    });

    testWidgets('leave out what the device cannot do', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx, commands: const []);

      expect(find.textContaining('Volume'), findsNothing);
      expect(find.text('Audio'), findsNothing);
      expect(find.text('Subtitles'), findsNothing);
      await ctx.press([down, down, right, select]);
      expect(find.text('Repeat'), findsNothing);
      expect(find.text('Send a message'), findsNothing);
      await ctx.finish();
    });

    testWidgets('change the tracks', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);

      await ctx.press([down, down, select]);
      await ctx.press([down, select]);
      await ctx.press([right, select]);
      await ctx.press([down, select]);

      expect(commandsTo(ctx), [
        {
          'Name': 'SetAudioStreamIndex',
          'Arguments': {'Index': '2'},
        },
        {
          'Name': 'SetSubtitleStreamIndex',
          'Arguments': {'Index': '3'},
        },
      ]);
      await ctx.finish();
    });

    testWidgets('follow the programmes of a channel, and go to the next channel', (tester) async {
      final ctx = await newContext(tester);
      final now = testNow(tester);
      Map<String, Object?> newChannel(String programme, Duration left) => {
        'Id': 'c1',
        'Name': 'Harbour One',
        'Type': 'TvChannel',
        'MediaType': 'Video',
        'CurrentProgram': {
          'Id': programme,
          'Name': programme,
          'Type': 'Program',
          'ChannelName': 'Harbour One',
          'StartDate': now.toUtc().toIso8601String(),
          'EndDate': now.add(left).toUtc().toIso8601String(),
        },
      };
      ctx.server.answers['GET /Items/c1'] = newChannel('News', const Duration(minutes: 1));
      final playing = newDevice(item: newChannel('News', const Duration(minutes: 1)), commands: ['ChannelUp']);
      ctx.server.answers['GET /Sessions'] = [playing];
      await choose(ctx);
      await say(ctx, playing);
      expect(find.text('News'), findsOneWidget);
      expect(find.textContaining('Harbour One'), findsWidgets);

      ctx.server.answers['GET /Items/c1'] = newChannel('Weather', const Duration(hours: 1));
      await ctx.settle(const Duration(minutes: 2));
      expect(find.text('Weather'), findsOneWidget);

      await ctx.press([right, right, right, right, select]);
      expect((commandsTo(ctx).single! as Map<String, Object?>)['Name'], 'ChannelUp');

      await ctx.press([LogicalKeyboardKey.channelUp]);
      expect(commandsTo(ctx), hasLength(2));
      expect((commandsTo(ctx).last! as Map<String, Object?>)['Name'], 'ChannelUp');
      await ctx.finish();
    });

    testWidgets('go by the clock of the server for what is on', (tester) async {
      final ctx = await newContext(tester);
      const behind = Duration(minutes: 10);
      final now = testNow(tester).add(behind);
      Map<String, Object?> newChannel(String programme) => {
        'Id': 'c1',
        'Type': 'TvChannel',
        'CurrentProgram': {
          'Name': programme,
          'Type': 'Program',
          'EndDate': now.add(const Duration(seconds: 15)).toUtc().toIso8601String(),
        },
      };
      ctx.server.answers.addAll({
        'GET /Items/c1': newChannel('News'),
        'GET /Sessions': [newDevice(item: newChannel('News'))],
      });
      ctx.services.clock.learn(now);
      await choose(ctx);
      await say(ctx, newDevice(item: newChannel('News')));

      ctx.server.answers['GET /Items/c1'] = newChannel('Weather');
      await ctx.settle(const Duration(seconds: 20));

      expect(find.text('Weather'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('name the artist and the album of a song', (tester) async {
      final ctx = await newContext(tester);
      final playing = newDevice(
        item: {
          'Id': 'm3',
          'Name': 'Lamp',
          'Type': 'Audio',
          'MediaType': 'Audio',
          'Artists': ['Mara Quill', 'Kilo Parade'],
          'Album': 'Borrowed Light',
        },
      );
      ctx.server.answers
        ..['GET /Sessions'] = [playing]
        ..remove('GET /Items/m3');
      await choose(ctx);
      await say(ctx, playing);

      expect(find.text('Mara Quill, Kilo Parade  ·  Borrowed Light'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('mark what plays there as a favourite', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);

      await ctx.press([down, down, right, right, select]);

      expect(ctx.server.to('/UserFavoriteItems/m3'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('go on with the next episode without starting over', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);
      await ctx.press([down, right]);

      await say(ctx, newDevice());
      await say(ctx, newDevice(item: newPlayingFilm(2)));
      expect(find.text('Film 2'), findsWidgets);
      await ctx.press([select]);

      expect(ordersTo(ctx), ['Seek']);
      await ctx.finish();
    });

    testWidgets('start with the timeline when something begins to play', (tester) async {
      final ctx = await newContext(tester);
      await choose(ctx);
      await ctx.press([right, select]);
      expect(find.text('Nothing is playing there'), findsOneWidget);

      await say(ctx, newDevice(item: newPlayingFilm(3)));
      await ctx.press([select]);

      expect(ordersTo(ctx), ['Pause']);
      await ctx.finish();
    });

    testWidgets('send a message with the name of the sender', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);
      await ctx.press([down, down, right, right, right, select]);
      await ctx.press([down, down, down, select]);
      expect(find.text('Appears on Bedroom'), findsOneWidget);

      await ctx.enter('hi');

      expect(commandsTo(ctx), [
        {
          'Name': 'DisplayMessage',
          'Arguments': {'Header': 'Message from Zed', 'Text': 'hi'},
        },
      ]);
      await ctx.finish();
    });

    testWidgets('lend the arrows to the device until Back', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);
      await ctx.press([down, down, right, right, right, select]);
      await ctx.press([down, select]);

      await ctx.press([up, left, select]);
      await ctx.hold(select);
      expect(commandsTo(ctx).map((body) => (body! as Map<String, Object?>)['Name']), [
        'MoveUp',
        'MoveLeft',
        'Select',
        'Back',
      ]);

      await ctx.back();
      expect(find.text('Send a message'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('lend it clicks as well', (tester) async {
      final ctx = await newContext(tester, window: const Size(1280, 800));
      await control(ctx);
      await ctx.press([down, down, right, right, right, select]);
      await ctx.press([down, select]);
      final mouse = TestMouse(ctx);

      await mouse.click(find.byIcon(AppIcons.arrowUp));
      await mouse.click(find.byIcon(AppIcons.check).last, button: kSecondaryButton);

      expect(commandsTo(ctx).map((body) => (body! as Map<String, Object?>)['Name']), ['MoveUp', 'Back']);
      await ctx.finish();
    });

    testWidgets('close when the device goes away, with whatever is open over them', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);
      await ctx.press([down, down, right, right, right, select]);
      expect(find.text('Send a message'), findsOneWidget);

      ctx.server.answers['POST /Sessions/s2/Playing/Pause'] = 404;
      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
      await ctx.back();
      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

      expect(find.byType(ControlScreen), findsNothing);
      expect(find.text('Bedroom is no longer connected'), findsOneWidget);
      expect(ctx.session.player.director, isNull);
      await ctx.finish();
    });

    testWidgets('say so when the device may not do something', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);

      ctx.server.answers['POST /Sessions/s2/Playing/Pause'] = 403;
      await ctx.press([select]);

      expect(find.text("Bedroom isn't allowed to do that"), findsOneWidget);
      expect(find.byType(ControlScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('end with the device left alone', (tester) async {
      final ctx = await newContext(tester);
      await control(ctx);

      await ctx.press([down, down, down, right, select]);

      expect(find.byType(ControlScreen), findsNothing);
      expect(ordersTo(ctx), isEmpty);
      expect(ctx.session.devices.current.value, isNull);
      await ctx.finish();
    });
  });
}
