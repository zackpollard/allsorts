import 'dart:async';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'growing_list_test.dart' show newList;
import 'playback_test.dart' show FakePlayer;

const _second = Duration(seconds: 1);

void main() {
  late FakePlayer player;
  late List<Duration> offered;

  /// Three pieces of three seconds, unless told otherwise.
  PieceSession newSut({List<double> pieces = const [3, 3, 3], void Function()? hangUp}) {
    player = FakePlayer();
    offered = [];
    return PieceSession(
      list: WholeList(newList(pieces), of: Uri.parse('http://server/a/main.m3u8')),
      offer: (start) async {
        offered.add(start);
        return Uri.parse('http://here/${start.inSeconds}.m3u8');
      },
      open: player.open,
      hangUp: hangUp ?? () {},
    );
  }

  /// One that plays from [start] seconds on, and counts from [origin] seconds there.
  Future<PieceSession> newPlaying({int start = 60, int origin = 0, void Function()? hangUp}) async {
    final sut = newSut(pieces: List.filled(10, start.toDouble()), hangUp: hangUp);
    player.onOpen = (session) => session.position = _second * origin;
    await sut.prepare(start: _second * start);
    await sut.play();
    player.current.position += _second;
    return sut;
  }

  test('begins with the piece it is wanted at, and counts from there', () async {
    final sut = newSut();
    await sut.prepare(start: _second * 4);
    await sut.play();
    player.current.position = _second;

    expect(offered, [_second * 3]);
    expect(player.current.uri.path, '/3.m3u8');
    expect(await sut.getPosition(), _second * 4);
    expect(player.current.log, isNot(contains(startsWith('seek'))));
  });

  for (final (what, before, now) in [
    ('from the beginning of its list', 0, 1),
    ('in the time of the video', 6, 7),
    ('in the time of the video as soon as it plays', 0, 7),
    ('from the beginning of its list as soon as it plays', 6, 1),
  ]) {
    test('knows where it is when the player counts $what', () async {
      final sut = newSut();
      player.onOpen = (session) => session.position = _second * before;
      await sut.prepare(start: _second * 6);
      await sut.play();
      expect(await sut.getPosition(), _second * 6);

      player.current.position = _second * now;

      expect(await sut.getPosition(), _second * 7);
      player.current.position += _second;
      expect(await sut.getPosition(), _second * 8);
    });
  }

  test('leaves the player alone when it is sent to where it begins', () async {
    final sut = newSut();
    await sut.prepare(start: _second * 4);

    await sut.seek(_second * 3);

    expect(player.sessions, hasLength(1));
  });

  for (final origin in [0, 60]) {
    test('lets a player that counts from $origin find its way in what is open', () async {
      final sut = await newPlaying(origin: origin);

      await sut.seek(_second * 180);

      expect(player.sessions, hasLength(1));
      expect(player.current.log.last, 'seek ${origin + 120}');
      expect(await sut.getPosition(), _second * 180);
      player.current.position += _second;
      expect(await sut.getPosition(), _second * 181);
      await sut.seek(_second * 60);
      expect(await sut.getPosition(), _second * 60);
      expect(player.sessions, hasLength(1));
    });
  }

  for (final (what, before, after) in [
    ('in the time of the video', 0, 180),
    ('from the beginning of its list', 60, 120),
    ('from the beginning of its list, a little later than asked,', 0, 126),
  ]) {
    test('knows where it is when the player counts $what after a jump', () async {
      final sut = await newPlaying(origin: before);
      player.current.landing = _second * after;

      await sut.seek(_second * 180);

      expect(await sut.getPosition(), _second * (after == 126 ? 186 : 180));
      expect(player.sessions, hasLength(1));
    });
  }

  for (final (what, start, before, after, place) in [
    ('goes over to the time of the video', 12, 0, 60, 60),
    ('goes over to the beginning of its list', 12, 12, 48, 60),
    ('ends up a little later than asked', 12, 0, 52, 64),
    ('ends up closer to another place', 6, 0, 58, 64),
  ]) {
    test('knows where it is when a player that began near the beginning of the video $what', () async {
      final sut = await newPlaying(start: start, origin: before);
      player.current.landing = _second * after;

      await sut.seek(_second * 60);

      expect(await sut.getPosition(), _second * place);
      expect(player.sessions, hasLength(1));
    });
  }

  test('begins anew where the player does not find its way, and does not send it again', () async {
    final sut = await newPlaying();
    player.current.landing = _second * 20;

    await sut.seek(_second * 180);
    await sut.play();
    player.current.position += _second;
    await sut.seek(_second * 190);

    expect(offered, [_second * 60, _second * 180, _second * 180]);
    expect(player.sessions.skip(1).expand((session) => session.log), isNot(contains(startsWith('seek'))));
  });

  test('begins anew when it does not know yet what the player counts from', () async {
    final sut = newSut();
    await sut.prepare(start: _second * 3);

    await sut.seek(_second * 6);

    expect(offered, [_second * 3, _second * 6]);
  });

  test('closes although the player never says where it is', () async {
    final sut = newSut();
    player.onOpen = (session) => session.holdPosition = Completer();
    unawaited(sut.prepare(start: _second * 4));
    await pumpEventQueue();

    await sut.close().timeout(_second);

    expect(player.current.isClosed, isTrue);
  });

  test('begins anew when the player refuses a jump', () async {
    final sut = await newPlaying();
    player.current.canSeek = false;

    await sut.seek(_second * 180);

    expect(offered, [_second * 60, _second * 180]);
    expect(await sut.getPosition(), _second * 180);
  });

  test('keeps nobody waiting for an answer from here while the player closes, and says that it does', () async {
    final log = <String>[];
    final sut = await newPlaying(hangUp: () => log.add('${player.current.log.last}, hang up'));
    final hold = player.current.holdClose = Completer();

    final jump = sut.seek(Duration.zero);
    await pumpEventQueue();

    expect(log, ['play, hang up']);
    expect((sut.isLeaving.value, player.sessions.length), (true, 1));
    hold.complete();
    await jump;
    expect((sut.isLeaving.value, player.sessions.length), (false, 2));
  });

  test('leaves the next film alone when it is closed during a jump', () async {
    var hangUps = 0;
    final sut = await newPlaying(hangUp: () => hangUps++);
    final hold = player.current.holdSeek = Completer();

    final jump = sut.seek(_second * 180);
    await sut.close();
    player.current.canSeek = false;
    hold.complete();

    await expectLater(jump, throwsA(isA<PlayerException>()));
    expect((hangUps, player.sessions.length), (0, 1));
  });

  test('keeps a player that does not get ready waiting for no answer from here while it closes', () async {
    final hold = Completer<void>();
    final sut = newSut(hangUp: hold.complete);
    player
      ..onOpen = ((session) => session.holdClose = hold)
      ..failures.add('No answer from the player');

    await expectLater(sut.prepare(start: _second * 4).timeout(_second), throwsA(isA<PlayerException>()));

    expect(player.current.isClosed, isTrue);
  });

  test('leaves the next film alone when it is closed before the player is ready', () async {
    var hangUps = 0;
    final sut = newSut(hangUp: () => hangUps++);
    final hold = player.holdPrepare = Completer();
    final outcome = expectLater(sut.prepare(start: _second * 4), throwsA(isA<PlayerException>()));
    await pumpEventQueue();

    await sut.close();
    hold.completeError(const PlayerException('Closed'));

    await outcome;
    expect((hangUps, player.sessions.length), (0, 1));
  });

  test('begins anew at the piece of a jump to before what is open, and plays on', () async {
    final sut = newSut();
    await sut.prepare(start: _second * 6);
    await sut.play();

    await sut.seek(_second);

    expect(offered, [_second * 6, Duration.zero]);
    expect(player.sessions.first.log.last, 'close');
    expect(player.current.log, containsAllInOrder(['prepare', 'play']));
    expect(await sut.getPosition(), Duration.zero);
  });
}
