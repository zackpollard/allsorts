import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_player.dart';
import 'package:client/platform/windows/late_player.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'players/memory_screen.dart';

class _PretendMpv implements Mpv {
  @override
  void Function(MpvEvent event)? onEvent;

  @override
  void watch(String name) {}

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final video = Uri.parse('http://server/video');
  late int loads;
  late MpvPlayer player;
  late LatePlayer sut;
  setUp(() {
    loads = 0;
    player = MpvPlayer(_PretendMpv(), screen: NoScreen(), logger: MemoryLogger());
    sut = LatePlayer(() async {
      loads++;
      return player;
    });
  });

  test('loads nothing before there is something to play, and then once', () async {
    expect((loads, sut.loaded.value), (0, null));

    await sut.open(video);
    await sut.open(video);

    expect((loads, sut.loaded.value), (1, player));
  });

  test('is there for the first video when it was told to load before', () async {
    await sut.load();
    await sut.open(video);

    expect(loads, 1);
  });

  test('keeps the shape of the picture that someone chose before', () async {
    sut.setPictureShape(PictureShape.zoom);

    await sut.open(video);
    expect(player.shape.value, PictureShape.zoom);

    sut.setPictureShape(PictureShape.fit);
    expect(player.shape.value, PictureShape.fit);
  });

  test('says when there is nothing to hear it with', () async {
    expect(sut.hasSoundOutput.value, isTrue);

    await sut.load();
    player.sound.isThere.value = false;

    expect(sut.hasSoundOutput.value, isFalse);
  });

  test('says that there is no player where none works', () async {
    final sut = LatePlayer(() async => null);

    await expectLater(sut.open(video), throwsA(isA<PlayerMissing>()));
  });
}
