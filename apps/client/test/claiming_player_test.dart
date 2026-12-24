import 'dart:async';

import 'package:client/platform/android/android_sound.dart';
import 'package:client/platform/android/claiming_player.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// Android with its one sound, of which this app asks what `Sound.kt` answers.
class _FakeAndroid {
  _FakeAndroid(this._messenger) {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return call.method == 'claim' ? await answer : null;
    });
  }

  static const _channel = MethodChannel('client/sound');

  final TestDefaultBinaryMessenger _messenger;
  final calls = <String>[];
  FutureOr<String> answer = 'ours';

  Future<void> tell(String claim) => _messenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall('change', claim)),
    (_) {},
  );
}

/// Remembers what it was told of the last video.
class _ToldPlayer extends FakePlayer {
  ({bool isGrowing, ExpectedPicture? picture, bool hasSound})? told;

  @override
  Future<PlayerSession> open(Uri uri, {bool isGrowing = false, ExpectedPicture? picture, bool hasSound = false}) {
    told = (isGrowing: isGrowing, picture: picture, hasSound: hasSound);
    return super.open(uri);
  }
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final uri = Uri.parse('http://server/video');
  late _FakeAndroid android;
  late _ToldPlayer player;
  late ClaimingPlayer sut;
  late List<PlayerEvent> events;
  setUp(() {
    android = _FakeAndroid(messenger);
    player = _ToldPlayer();
    sut = ClaimingPlayer(player, AndroidSound());
    events = [];
  });

  Future<PlayerSession> open() async {
    final session = await sut.open(uri);
    session.events.listen(events.add);
    return session;
  }

  Matcher isInterrupted({required bool isBrief}) =>
      isA<PlayerInterrupted>().having((event) => event.isBrief, 'isBrief', isBrief);

  test('asks for the sound right before it plays, and gives it back with a pause and at the end', () async {
    final session = await open();
    await session.prepare();
    expect(android.calls, isEmpty);

    await session.play();
    expect(
      [android.calls, player.sessions.single.log],
      [
        ['claim'],
        ['play'],
      ],
    );
    await session.pause();
    expect(
      [android.calls, player.sessions.single.log],
      [
        ['claim', 'giveBack'],
        ['play', 'pause'],
      ],
    );
    await session.play();
    await session.close();

    expect(android.calls, ['claim', 'giveBack', 'claim', 'giveBack']);
    expect(events, isEmpty);
  });

  for (final (claim, isBrief) in [('lent', true), ('lost', false)]) {
    test('is quiet and says so when the sound is $claim', () async {
      final session = await open();
      await session.play();

      await android.tell(claim);

      expect(player.sessions.single.log, ['play', 'pause']);
      expect(events, [isInterrupted(isBrief: isBrief)]);
    });

    test('does not play while the sound is $claim', () async {
      android.answer = claim;
      final session = await open();

      await session.play();

      expect(player.sessions.single.log, isNot(contains('play')));
      expect(events, [isInterrupted(isBrief: isBrief)]);
    });
  }

  test('says when it may go on, but does not by itself', () async {
    final session = await open();
    await session.play();
    await android.tell('lent');
    events.clear();

    await android.tell('ours');

    expect(events, [isA<PlayerReleased>()]);
    expect(player.sessions.single.log, ['play', 'pause']);
  });

  test('says when what was lent is lost after all', () async {
    final session = await open();
    await session.play();
    await android.tell('lent');

    await android.tell('lost');

    expect(events, [isInterrupted(isBrief: true), isInterrupted(isBrief: false)]);
  });

  test('gives up its place once someone pauses during a call', () async {
    final session = await open();
    await session.play();
    await android.tell('lent');

    await session.pause();

    expect(android.calls.last, 'giveBack');
  });

  test('has the next one hear that a call is over', () async {
    final first = await open();
    await first.play();
    await android.tell('lent');
    await first.close();
    expect(android.calls, ['claim']);
    await open();
    events.clear();

    await android.tell('ours');

    expect(events, [isA<PlayerReleased>()]);
  });

  test('gives back what comes after everything was closed', () async {
    final session = await open();
    await session.play();
    await android.tell('lent');
    await session.close();

    await android.tell('ours');

    expect(android.calls, ['claim', 'giveBack']);
    expect(events, [isInterrupted(isBrief: true)]);
  });

  for (final (what, stop) in [
    ('paused', (PlayerSession session) => session.pause()),
    ('closed', (PlayerSession session) => session.close()),
  ]) {
    test('does not start when it was $what before the answer came', () async {
      final answer = Completer<String>();
      android.answer = answer.future;
      final session = await open();
      final started = session.play();

      await stop(session);
      answer.complete('ours');
      await started;

      expect(player.sessions.single.log, isNot(contains('play')));
      expect(android.calls.last, 'giveBack');
    });
  }

  test('goes by the answer and not by what happened before it', () async {
    final session = await open();
    await session.play();
    final answer = Completer<String>();
    android.answer = answer.future;
    final started = session.play();

    await android.tell('lost');
    answer.complete('ours');
    await started;

    expect(events, isEmpty);
    expect(player.sessions.single.log, ['play', 'play']);
  });

  test('gives the sound back though the player does not let go', () async {
    final session = await open();
    await session.play();
    player.sessions.single.canClose = false;

    await expectLater(session.close(), throwsA(isA<PlayerException>()));

    expect(android.calls.last, 'giveBack');
  });

  test('passes on what is known of the video', () async {
    const picture = (aspectRatio: 1.5, frameRate: 24.0);

    await sut.open(uri, isGrowing: true, picture: picture, hasSound: true);

    expect(player.told, (isGrowing: true, picture: picture, hasSound: true));
  });

  test('passes on that nothing follows', () {
    sut.rest();

    expect(player.rests, 1);
  });

  test('passes on what the player says', () async {
    await open();

    player.sessions.single.sink.add(const PlayerEnded());

    expect(events, [isA<PlayerEnded>()]);
  });
}
