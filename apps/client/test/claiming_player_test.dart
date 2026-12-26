import 'dart:async';

import 'package:client/platform/shared/claiming_player.dart';
import 'package:client/platform/shared/device_sound.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// A device with its one sound, of which this app asks what `Sound.kt` and `Sound.swift` answer.
class _FakeDevice {
  _FakeDevice(this._messenger) {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      isVideo = call.arguments ?? isVideo;
      return call.method == 'claim' ? await answer : null;
    });
  }

  static const _channel = MethodChannel('client/sound');

  final TestDefaultBinaryMessenger _messenger;
  final calls = <String>[];

  /// What it was last told about the claim.
  Object? isVideo;
  FutureOr<String> answer = 'ours';

  Future<void> tell(String claim) => _messenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall('change', claim)),
    (_) {},
  );
}

/// Remembers what it was told of the last video.
class _ToldPlayer extends FakePlayer {
  ({bool isGrowing, ExpectedPicture? picture, bool hasSound, bool isSoundAlone})? told;

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) {
    told = (isGrowing: isGrowing, picture: picture, hasSound: hasSound, isSoundAlone: isSoundAlone);
    return super.open(uri);
  }
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final uri = Uri.parse('http://server/video');
  late _FakeDevice device;
  late _ToldPlayer player;
  late ClaimingPlayer sut;
  late List<PlayerEvent> events;
  setUp(() {
    device = _FakeDevice(messenger);
    player = _ToldPlayer();
    sut = ClaimingPlayer(player, DeviceSound());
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
    expect(device.calls, isEmpty);

    await session.play();
    expect(
      [device.calls, player.sessions.single.log],
      [
        ['claim'],
        ['play'],
      ],
    );
    await session.pause();
    expect(
      [device.calls, player.sessions.single.log],
      [
        ['claim', 'giveBack'],
        ['play', 'pause'],
      ],
    );
    await session.play();
    await session.close();

    expect(device.calls, ['claim', 'giveBack', 'claim', 'giveBack']);
    expect(events, isEmpty);
  });

  for (final (claim, isBrief) in [('lent', true), ('lost', false)]) {
    test('is quiet and says so when the sound is $claim', () async {
      final session = await open();
      await session.play();

      await device.tell(claim);

      expect(player.sessions.single.log, ['play', 'pause']);
      expect(events, [isInterrupted(isBrief: isBrief)]);
    });

    test('does not play while the sound is $claim', () async {
      device.answer = claim;
      final session = await open();

      await session.play();

      expect(player.sessions.single.log, isNot(contains('play')));
      expect(events, [isInterrupted(isBrief: isBrief)]);
    });
  }

  test('says when it may go on, but does not by itself', () async {
    final session = await open();
    await session.play();
    await device.tell('lent');
    events.clear();

    await device.tell('ours');

    expect(events, [isA<PlayerReleased>()]);
    expect(player.sessions.single.log, ['play', 'pause']);
  });

  test('says when what was lent is lost after all', () async {
    final session = await open();
    await session.play();
    await device.tell('lent');

    await device.tell('lost');

    expect(events, [isInterrupted(isBrief: true), isInterrupted(isBrief: false)]);
  });

  group('once the sound is lost', () {
    Future<PlayerSession> lose() async {
      final session = await open();
      await session.play();
      await device.tell('lost');
      events.clear();
      return session;
    }

    test('it waits for someone, also after a call', () async {
      await lose();

      await device.tell('lent');
      await device.tell('ours');

      expect(events, isEmpty);
      expect(player.sessions.single.log, ['play', 'pause']);
    });

    test('the next one waits as well', () async {
      await (await lose()).close();
      await open();

      await device.tell('lent');
      await device.tell('ours');

      expect(events, isEmpty);
    });

    test('someone who plays again gets it back after a call', () async {
      final session = await lose();
      await session.play();

      await device.tell('lent');
      await device.tell('ours');

      expect(events, [isInterrupted(isBrief: true), isA<PlayerReleased>()]);
    });

    test('so does someone who tried to during the call', () async {
      final session = await lose();
      await device.tell('lent');
      device.answer = 'lost';
      await session.play();
      events.clear();

      await device.tell('ours');

      expect(events, [isA<PlayerReleased>()]);
    });
  });

  test('gives up its place once someone pauses during a call', () async {
    final session = await open();
    await session.play();
    await device.tell('lent');

    await session.pause();

    expect(device.calls.last, 'giveBack');
  });

  test('has the next one hear that a call is over', () async {
    final first = await open();
    await first.play();
    await device.tell('lent');
    await first.close();
    expect(device.calls, ['claim']);
    await open();
    events.clear();

    await device.tell('ours');

    expect(events, [isA<PlayerReleased>()]);
  });

  test('gives back what comes after everything was closed', () async {
    final session = await open();
    await session.play();
    await device.tell('lent');
    await session.close();

    await device.tell('ours');

    expect(device.calls, ['claim', 'giveBack']);
    expect(events, [isInterrupted(isBrief: true)]);
  });

  for (final (what, stop) in [
    ('paused', (PlayerSession session) => session.pause()),
    ('closed', (PlayerSession session) => session.close()),
  ]) {
    test('does not start when it was $what before the answer came', () async {
      final answer = Completer<String>();
      device.answer = answer.future;
      final session = await open();
      final started = session.play();

      await stop(session);
      answer.complete('ours');
      await started;

      expect(player.sessions.single.log, isNot(contains('play')));
      expect(device.calls.last, 'giveBack');
    });
  }

  test('goes by the answer and not by what happened before it', () async {
    final session = await open();
    await session.play();
    final answer = Completer<String>();
    device.answer = answer.future;
    final started = session.play();

    await device.tell('lost');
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

    expect(device.calls.last, 'giveBack');
  });

  test('passes on what is known of the video', () async {
    const picture = (aspectRatio: 1.5, frameRate: 24.0, mayScreenFollow: true);

    await sut.open(uri, isGrowing: true, picture: picture, hasSound: true, isSoundAlone: true);

    expect(player.told, (isGrowing: true, picture: picture, hasSound: true, isSoundAlone: true));
  });

  for (final (what, picture) in [
    ('film', (aspectRatio: 1.5, frameRate: null, mayScreenFollow: true)),
    ('song', null),
  ]) {
    test('says whether it is for a $what', () async {
      final session = await sut.open(uri, picture: picture);

      await session.play();

      expect(device.isVideo, picture != null);
    });
  }

  test('passes on the subtitles in the file', () async {
    player.inside = [(kind: SubtitleKind.text, language: 'en')];
    final session = await sut.open(uri);
    final came = <InnerPiece>[];

    expect(await session.listSubtitles(), player.inside);
    session.readSubtitles(0).listen(came.addAll);
    player.sessions.single.inner[0]!.add([const InnerCue(start: Duration.zero, text: 'Hello')]);

    expect((came.single as InnerCue).text, 'Hello');
  });

  group('where the others go on at once', () {
    setUp(() => sut = ClaimingPlayer(player, DeviceSound(), waitsForRest: true));

    test('keeps the sound for as long as something may follow', () async {
      final film = await open();
      await film.play();
      await film.pause();
      await film.close();
      await (await open()).play();

      expect(device.calls, ['claim', 'claim']);
    });

    test('gives it back once nothing does', () async {
      final film = await open();
      await film.play();
      await film.close();

      sut.rest();

      expect(device.calls, ['claim', 'giveBack']);
      expect(player.rests, 1);
    });

    test('keeps it for what is open by then', () async {
      await (await open()).play();

      sut.rest();

      expect(device.calls, ['claim']);
    });
  });

  test('passes on that nothing follows', () {
    sut.rest();

    expect(device.calls, isEmpty);
    expect(player.rests, 1);
  });

  test('passes on what the player says', () async {
    await open();

    player.sessions.single.sink.add(const PlayerEnded());

    expect(events, [isA<PlayerEnded>()]);
  });
}
