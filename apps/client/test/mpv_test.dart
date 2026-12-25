import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:client/platform/linux/video_texture.dart';
import 'package:client/platform/shared/c_library.dart';
import 'package:client/platform/shared/mpv/mpv_capabilities.dart';
import 'package:client/platform/shared/mpv/player_licences.dart';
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

    test('says that nobody asked the computer, which may be too slow for some of it', () {
      expect(sut.isReported, isFalse);
    });

    test('leaves Dolby Vision without another picture to the server', () {
      final hevc = sut.video.last;

      expect(hevc.ranges, containsAll([VideoRangeType.hdr10, VideoRangeType.hlg, VideoRangeType.doviWithHDR10]));
      expect([...hevc.ranges, ...hevc.rangesInFiles], isNot(contains(VideoRangeType.dovi)));
    });

    test('shows the HDR that the screen has, and none without', () {
      expect(sut.hdr, isEmpty);

      final bright = mpvCapabilities((codecs: {'hevc'}, files: {}), hdr: const [VideoRangeType.hdr10]);

      expect(bright.hdr, [VideoRangeType.hdr10]);
    });
  });

  group('readPlayerLicences', () {
    late Directory home;

    setUp(() => home = Directory.systemTemp.createTempSync('licences'));
    tearDown(() => home.deleteSync(recursive: true));

    test('says of each library where its source is, and leaves out what only builds them', () async {
      File('${home.path}/sources.txt').writeAsStringSync(
        '# name version sha256 address\n'
        'mpv 0.42.0 abc https://example.com/mpv.tar.gz\n'
        'meson 1.13.1 def https://example.com/meson.tar.gz\n',
      );
      File('${home.path}/mpv.txt').writeAsStringSync('The licence of mpv');

      final licences = await readPlayerLicences(home).toList();

      expect(licences.expand((licence) => licence.packages), ['mpv']);
      expect(licences.expand((licence) => licence.paragraphs).map((paragraph) => paragraph.text), [
        'mpv 0.42.0, https://example.com/mpv.tar.gz',
        'The licence of mpv',
      ]);
    });

    test('says where to find what was changed in a library', () async {
      File('${home.path}/sources.txt').writeAsStringSync('mpv 0.42.0 abc https://example.com/mpv.tar.gz\n');
      File('${home.path}/mpv.txt').writeAsStringSync('The licence of mpv');
      final change = File('${home.path}${Platform.pathSeparator}player_mpv.patch')..createSync();

      final licence = (await readPlayerLicences(home).toList()).single;

      expect(licence.paragraphs.map((paragraph) => paragraph.text), [
        'mpv 0.42.0, https://example.com/mpv.tar.gz',
        'Changed for Everyfin, as ${change.path} says. The scripts beside that are how it was built.',
        'The licence of mpv',
      ]);
    });

    test('has none to tell where the app came without a player', () async {
      expect(await readPlayerLicences(home).toList(), isEmpty);
    });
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
