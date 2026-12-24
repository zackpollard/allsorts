import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_player.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'players/memory_screen.dart';

/// Does all it is told, and says only what a test has it say.
class _PretendMpv implements Mpv {
  @override
  void Function(MpvEvent event)? onEvent;

  @override
  void watch(String name) {}

  @override
  Future<int> load(Uri uri, {required Map<String, String> options}) async => 1;

  @override
  Future<void> command(List<String> words) async {}

  @override
  Future<void> set(String name, Object value) async {}

  @override
  Future<String?> get(String name) async => null;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('at the end of a film of 20 seconds whose connection broke off', () {
    late _PretendMpv mpv;
    late Future<PlayerEvent> sut;

    void loadUntil(String? seconds) => mpv.onEvent!(MpvChanged('demuxer-cache-time', seconds));

    setUp(() async {
      mpv = _PretendMpv();
      final session = await MpvPlayer(mpv, screen: NoScreen(), logger: MemoryLogger()).open(Uri.parse('http://film'));
      sut = session.events.first;
      final opening = session.prepare();
      await pumpEventQueue();
      mpv.onEvent!(const MpvStarted(1));
      mpv.onEvent!(const MpvLanded());
      await opening;
      await session.play();
      mpv.onEvent!(const MpvChanged('duration', '20.021'));
      mpv.onEvent!(const MpvSaid('ffmpeg', 'http: Stream ends prematurely', isError: true));
    });

    test('it is over when the rest came after all', () async {
      loadUntil('19.988');
      mpv.onEvent!(const MpvEnded(1, MpvEnd.reached, null));

      expect(await sut, isA<PlayerEnded>());
    });

    test('it is over as well when mpv has forgotten by then how far it was', () async {
      loadUntil('19.988');
      loadUntil(null);
      mpv.onEvent!(const MpvEnded(1, MpvEnd.reached, null));

      expect(await sut, isA<PlayerEnded>());
    });

    test('it failed when the rest never came', () async {
      loadUntil('10');
      loadUntil(null);
      mpv.onEvent!(const MpvEnded(1, MpvEnd.reached, null));

      expect(await sut, isA<PlayerFailed>());
    });

    test('it failed when nothing came of the place someone jumped to', () async {
      loadUntil('19.988');
      mpv.onEvent!(const MpvJumped());
      loadUntil(null);
      mpv.onEvent!(const MpvEnded(1, MpvEnd.reached, null));

      expect(await sut, isA<PlayerFailed>());
    });
  });
}
