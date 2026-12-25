import 'package:core/core.dart';
import 'package:test/test.dart';

import 'growing_list_test.dart' show newList;
import 'playback_test.dart' show FakePlayer;

const _second = Duration(seconds: 1);

void main() {
  late FakePlayer player;
  late List<Duration> offered;

  /// Three pieces of three seconds.
  PieceSession newSut() {
    player = FakePlayer();
    offered = [];
    return PieceSession(
      list: WholeList(newList([3, 3, 3]), of: Uri.parse('http://server/a/main.m3u8')),
      offer: (start) async {
        offered.add(start);
        return Uri.parse('http://here/${start.inSeconds}.m3u8');
      },
      open: player.open,
    );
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

  test('begins anew at the piece of every jump, and plays on', () async {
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
