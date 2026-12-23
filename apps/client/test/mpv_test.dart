import 'dart:ffi' hide Size;

import 'package:client/platform/linux/video_texture.dart';
import 'package:client/platform/shared/c_library.dart';
import 'package:client/platform/shared/mpv/mpv_capabilities.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

void main() {
  group('withTexts', () {
    test('lends each text and an end, however the letters are written', () {
      final read = withTexts(['loadfile', '', 'Käse 映画'], (texts) {
        expect(texts[3], nullptr);
        return [for (var index = 0; index < 3; index++) readText(texts[index])];
      });

      expect(read, ['loadfile', '', 'Käse 映画']);
    });
  });

  group('mpvCapabilities', () {
    final sut = mpvCapabilities((codecs: {'h264', 'hevc', 'aac', 'flac', 'subrip'}, files: {'matroska', 'flac'}));

    test('asks for what this mpv can decode, and nothing else', () {
      expect(sut.video.map((video) => video.codec), ['h264', 'hevc']);
      expect(sut.audioCodecs, ['aac', 'flac']);
      expect(sut.segmentAudioCodecs, ['aac']);
      expect(sut.containers, ['mkv', 'webm']);
      expect(sut.audioContainers, ['flac', 'mka', 'webma', 'webm']);
    });

    test('leaves Dolby Vision without another picture to the server', () {
      final hevc = sut.video.last;

      expect(hevc.ranges, containsAll([VideoRangeType.hdr10, VideoRangeType.hlg, VideoRangeType.doviWithHDR10]));
      expect([...hevc.ranges, ...hevc.rangesInFiles], isNot(contains(VideoRangeType.dovi)));
    });

    test('shows no HDR', () => expect(sut.hdr, isEmpty));
  });

  group('VideoPicture', () {
    final (id, picture, shape) = (ValueNotifier<int?>(1), ValueNotifier<Size?>(null), ValueNotifier(PictureShape.fit));
    Future<void> show(WidgetTester tester, {required double density}) async {
      tester.view
        ..devicePixelRatio = density
        ..physicalSize = const Size(1501, 900);
      addTearDown(tester.view.reset);
      final sut = VideoPicture(texture: id, picture: picture, shape: shape);
      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: sut));
    }

    testWidgets('shows nothing until there is a picture', (tester) async {
      picture.value = null;
      await show(tester, density: 1);
      expect(find.byType(Texture), findsNothing);

      picture.value = const Size(1920, 800);
      await tester.pump();
      expect(find.byType(Texture), findsOneWidget);
    });

    testWidgets('has the video drawn in as many points as it takes up on the screen', (tester) async {
      picture.value = const Size(1920, 800);
      await show(tester, density: 1.25);

      // 1501 points wide make 625.4 high, and half a point cannot be drawn.
      expect(tester.renderObject<RenderBox>(find.byType(Texture)).size, const Size(1501, 626));
      expect(tester.getSize(find.byType(FittedBox)), within(distance: 0.01, from: const Size(1501, 626) / 1.25));
    });
  });
}
