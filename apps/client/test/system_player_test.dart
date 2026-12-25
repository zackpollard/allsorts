import 'dart:async';

import 'package:client/constants.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _minute = Duration(minutes: 1);
final _other = Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Ann', token: 't2');

/// A phone where nobody has opened the app, with what it [kept] from last time.
Future<TestContext> _begin(WidgetTester tester, {Map<String, String> kept = const {}, bool isSignedIn = true}) async {
  final ctx = TestContext(tester, MusicServer(songs: 3).all());
  ctx.platform.store.values.addAll(kept);
  final songs = {for (var i = 1; i <= 3; i++) 's$i': newSong(i, extra: _picture)};
  ctx.server.answers
    ..addAll({for (final MapEntry(key: id, value: song) in songs.entries) 'GET /Items/$id': song})
    ..['GET /Items'] = (ApiRequest request) =>
        newPage([for (final id in request.uri.queryParametersAll['ids'] ?? const <String>[]) ?songs[id]]);
  ctx.platform.hasWindow = Observable(false);
  await ctx.begin(isSignedIn: isSignedIn, phone: _phone);
  await ctx.settle();
  return ctx;
}

const _picture = {'AlbumPrimaryImageTag': 'cover'};

Future<void> _play(TestContext ctx, List<String> ids) async {
  unawaited(ctx.session.entrance.playTitles(ids));
  await ctx.settle();
}

Future<void> _playFilm(TestContext ctx) async {
  ctx.server.answers['GET /Items/m1'] = newFilm(1);
  unawaited(ctx.session.player.play(BaseItemDto(newFilm(1))));
  await ctx.settle();
}

Future<void> _press(TestContext ctx, ControlButton button) async {
  unawaited(ctx.session.entrance.press(ControlPress(button)));
  await ctx.settle();
}

/// What a phone keeps of someone who left in the middle of the second song.
Future<Map<String, String>> _listen(WidgetTester tester) async {
  final ctx = await _begin(tester);
  await _play(ctx, ['s1', 's2', 's3']);
  await _press(ctx, ControlButton.next);
  await ctx.session.player.seekTo(_minute);
  await ctx.settle();
  final kept = {...ctx.platform.store.values};
  await ctx.finish();
  return kept;
}

extension on TestContext {
  FakeSystemPlayer get system => platform.systemPlayer!;

  PlaybackPhase get phase => session.player.playback.state.value.phase;

  Future<bool?> goOn() async {
    bool? answer;
    unawaited(system.goOn().then((isOn) => answer = isOn));
    await settle();
    return answer;
  }
}

void main() {
  group('remembers for the device', () {
    testWidgets('each song once, with its picture', (tester) async {
      final ctx = await _begin(tester);
      ctx.servePictures();
      expect(ctx.system.log, [null], reason: 'nothing was heard here yet');

      await _play(ctx, ['s1', 's2']);
      await ctx.settle(_minute);
      await _press(ctx, ControlButton.next);

      final [first!, second!] = ctx.system.log.skip(1).toList();
      expect((first.id, first.name, first.detail), ('s1', 'Song 1', 'Ada'));
      expect(first.picture, isNotEmpty);
      expect(second.name, 'Song 2');
      await ctx.finish();
    });

    testWidgets('a song also when its picture cannot be had', (tester) async {
      final ctx = await _begin(tester);
      ctx.servePictures().isDown = true;

      await _play(ctx, ['s1']);

      expect((ctx.system.log.last!.name, ctx.system.log.last!.picture), ('Song 1', null));
      await ctx.finish();
    });

    testWidgets('nothing once somebody else is here, and what they heard once they are back', (tester) async {
      final ctx = await _begin(tester);
      final account = ctx.session.account;
      await _play(ctx, ['s1']);

      await ctx.services.accounts.signIn(_other, address: Uri.parse('http://server'));
      await ctx.settle();
      expect(ctx.system.log.last, isNull);
      await ctx.services.accounts.activate(account);
      await ctx.settle();
      expect(ctx.system.log.last!.name, 'Song 1');

      await ctx.services.signOut(account);
      await ctx.settle();
      expect(ctx.system.log.last, isNull);
      await ctx.finish();
    });

    testWidgets('nothing again that it knows since last time', (tester) async {
      final ctx = await _begin(tester, kept: await _listen(tester));

      expect(ctx.system.log, isEmpty);
      await ctx.finish();
    });
  });

  testWidgets('says that a video is on until it is over, also while it waits out of sight', (tester) async {
    final ctx = await _begin(tester);
    ctx.platform.hasWindow!.value = true;
    await _play(ctx, ['s1']);
    expect(ctx.system.videos, isEmpty);

    await _playFilm(ctx);
    expect(ctx.system.videos, [true]);
    ctx.platform.hasWindow!.value = false;
    await ctx.settle();
    expect(ctx.system.videos, [true]);
    ctx.platform.hasWindow!.value = true;
    await ctx.settle();
    await _press(ctx, ControlButton.stop);

    expect(ctx.system.videos, [true, false]);
    await ctx.finish();
  });

  testWidgets('says that no video is on any more once somebody else is here', (tester) async {
    final ctx = await _begin(tester);
    ctx.platform.hasWindow!.value = true;
    await _playFilm(ctx);

    await ctx.services.accounts.signIn(_other, address: Uri.parse('http://server'));
    await ctx.settle();

    expect(ctx.system.videos, [true, false]);
    await ctx.finish();
  });

  group('goes on', () {
    testWidgets('with the queue of last time where it was', (tester) async {
      final ctx = await _begin(tester, kept: await _listen(tester));

      expect(await ctx.goOn(), isTrue);

      final QueuePlayer(:state, :queue, :playback) = ctx.session.player;
      expect((state.value.item?.id, queue.state.value.entries.length), ('s2', 3));
      expect(playback.state.value.phase, PlaybackPhase.playing);
      expect(ctx.platform.player.sessions.single.log, contains('seek ${_minute.inSeconds}'));
      await ctx.finish();
    });

    testWidgets('with what is only paused', (tester) async {
      final ctx = await _begin(tester);
      await _play(ctx, ['s1']);
      await _press(ctx, ControlButton.pause);

      expect(await ctx.goOn(), isTrue);

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('with nothing where nobody is signed in', (tester) async {
      final ctx = await _begin(tester, isSignedIn: false);

      expect(await ctx.goOn(), isFalse);
      await ctx.finish();
    });

    testWidgets('with nothing while the server is away', (tester) async {
      final ctx = await _begin(tester, kept: await _listen(tester));
      ctx.server.answers['GET /Items'] = const ServerUnreachable('');

      expect(await ctx.goOn(), isFalse);

      expect(ctx.session.player.isIdle, isTrue);
      await ctx.finish();
    });
  });

  group('music that stands still out of sight', () {
    testWidgets('is let go of after a while, and goes on from there', (tester) async {
      final ctx = await _begin(tester);
      await _play(ctx, ['s1']);
      await _press(ctx, ControlButton.pause);
      await ctx.settle(unseenPauseLimit - _minute);
      expect(ctx.server.to('/Sessions/Playing/Stopped'), isEmpty);

      await ctx.settle(_minute);

      expect(ctx.socket.isOpen, isFalse);
      expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
      expect(ctx.platform.player.sessions.single.log, contains('close'));
      expect(await ctx.goOn(), isTrue);
      expect((ctx.phase, ctx.socket.isOpen), (PlaybackPhase.playing, true));
      await ctx.finish();
    });

    testWidgets('has as long again after every time it went on', (tester) async {
      final ctx = await _begin(tester);
      await _play(ctx, ['s1']);
      for (var i = 0; i < 2; i++) {
        await _press(ctx, ControlButton.pause);
        await ctx.settle(unseenPauseLimit - _minute);
        await _press(ctx, ControlButton.play);
      }

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.server.to('/Sessions/Playing/Stopped'), isEmpty);
      await ctx.finish();
    });

    testWidgets('is let go of as well once it has come to its end', (tester) async {
      final ctx = await _begin(tester);
      await _play(ctx, ['s1']);

      await ctx.finishSong();
      expect((ctx.session.player.isIdle, ctx.socket.isOpen), (true, true));
      await ctx.settle(unseenPauseLimit);

      expect(ctx.socket.isOpen, isFalse);
      await ctx.finish();
    });

    testWidgets('is kept for as long as a call takes, and goes on after it', (tester) async {
      final ctx = await _begin(tester);
      await _play(ctx, ['s1']);

      ctx.platform.player.sessions.single.sink.add(const PlayerInterrupted(isBrief: true));
      await ctx.settle(unseenPauseLimit * 3);
      expect(ctx.phase, PlaybackPhase.paused);
      ctx.platform.player.sessions.single.sink.add(const PlayerReleased());
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    for (final (what, end) in <(String, Future<void> Function(TestContext))>[
      (
        'the sound is gone for good after a call',
        (ctx) async => ctx.platform.player.sessions.single.sink.add(const PlayerInterrupted()),
      ),
      ('somebody pressed pause during a call', (ctx) => _press(ctx, ControlButton.pause)),
    ]) {
      testWidgets('is let go of a while after $what', (tester) async {
        final ctx = await _begin(tester);
        await _play(ctx, ['s1']);
        ctx.platform.player.sessions.single.sink.add(const PlayerInterrupted(isBrief: true));
        await ctx.settle(unseenPauseLimit * 3);

        await end(ctx);
        await ctx.settle(unseenPauseLimit - _minute);
        expect(ctx.server.to('/Sessions/Playing/Stopped'), isEmpty);
        await ctx.settle(_minute);

        expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
        expect(ctx.socket.isOpen, isFalse);
        await ctx.finish();
      });
    }

    testWidgets('stays as it is while somebody looks, and where nothing could bring it back', (tester) async {
      for (final isPhone in [true, false]) {
        final ctx = TestContext(tester, MusicServer(songs: 3).all());
        await ctx.start(phone: isPhone ? _phone : null);
        if (!isPhone) {
          ctx.platform.setWindow(isThere: false);
        }
        await ctx.playSongs(3);
        await _press(ctx, ControlButton.pause);

        await ctx.settle(unseenPauseLimit + _minute);

        expect(ctx.server.to('/Sessions/Playing/Stopped'), isEmpty);
        await ctx.finish();
      }
    });
  });

  testWidgets('before the app ends the server hears where someone stopped', (tester) async {
    final ctx = await _begin(tester);
    await _play(ctx, ['s1']);
    await _press(ctx, ControlButton.pause);

    var isDone = false;
    unawaited(ctx.system.rest().then((_) => isDone = true));
    await ctx.settle();

    expect(isDone, isTrue);
    expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
    expect(ctx.socket.isOpen, isFalse);
    await ctx.finish();
  });
}
