import 'package:client/platform/webos/tv_services.dart';
import 'package:client/platform/webos/webos_capabilities.dart';
import 'package:client/platform/webos/webos_facts.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'tv_bus.dart';

const _properties = 'com.webos.service.tv.systemproperty/getSystemInfo';
const _oled = {
  'tv.model.modelname': 'OLED55C5ELB',
  'tv.nyx.platformVersion': '11.2.0',
  'tv.nyx.firmwareVersion': '33.20.71',
  'tv.hw.panelResolution': 'UD',
  'tv.model.supportHDR': true,
  'tv.config.supportDolbyHDRContents': true,
  'tv.model.edidType': 'dts',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WebosFacts', () {
    late TvBus bus;

    setUp(() => bus = TvBus());

    Future<WebosFacts> ask() => WebosFacts.ask(TvServices(MemoryLogger()));

    test('reads what the TV is made of', () async {
      bus.configs.addAll(_oled);
      final facts = await ask();

      expect((facts.model, facts.system, facts.firmware), ('OLED55C5ELB', '11.2.0', '33.20.71'));
      expect((facts.panelWidth, facts.hasHdr, facts.hasDolbyVision, facts.hasDts), (3840, true, true, true));
      expect(facts.isReported, isTrue);
    });

    test('loses nothing but what the TV refuses to say', () async {
      bus.configs.addAll(_oled);
      bus.secrets.add('tv.model.edidType');
      final facts = await ask();

      expect((facts.panelWidth, facts.hasHdr, facts.hasDolbyVision, facts.hasDts), (3840, true, true, null));
      expect(facts.isReported, isTrue);
    });

    test('is content with the little that every app may ask', () async {
      bus.answers[_properties] = {
        'modelName': '43UA73',
        'sdkVersion': '11.0.1',
        'firmwareVersion': '1.2',
        'UHD': 'true',
      };
      final facts = await ask();

      expect((facts.model, facts.system, facts.firmware, facts.panelWidth), ('43UA73', '11.0.1', '1.2', 3840));
      expect((facts.hasHdr, facts.hasDolbyVision, facts.hasDts), (null, null, null));
      expect(facts.isReported, isFalse);
    });

    for (final (said, isUhd, width) in [
      ('8K', null, 7680),
      ('UD', null, 3840),
      ('FHD', 'true', 1920),
      ('HD', null, 1920),
      (null, 'false', 1920),
      (null, null, null),
    ]) {
      test('takes "$said" and "$isUhd" for a screen of $width', () {
        final facts = WebosFacts.of(config: {'tv.hw.panelResolution': said}, properties: {'UHD': isUhd});

        expect(facts.panelWidth, width);
      });
    }

    test('takes an empty text, or one in place of a yes, for no answer', () {
      final facts = WebosFacts.of(
        config: const {'tv.model.modelname': '', 'tv.model.supportHDR': 'yes'},
        properties: const {},
      );

      expect((facts.model, facts.hasHdr), (null, null));
    });
  });

  group('webosCapabilities', () {
    VideoSupport find(PlaybackCapabilities capabilities, String codec) =>
        capabilities.video.singleWhere((video) => video.codec == codec);

    const oled = WebosFacts(panelWidth: 3840, hasHdr: true, hasDolbyVision: true, hasDts: true);

    test('plays all that a TV with Dolby Vision and DTS has', () {
      final sut = webosCapabilities(oled);
      final hevc = find(sut, 'hevc');

      expect((hevc.maxWidth, hevc.maxHeight, hevc.maxBitDepth), (3840, 2160, 10));
      expect(hevc.ranges, containsAll([VideoRangeType.dovi, VideoRangeType.hdr10, VideoRangeType.sdr]));
      expect(hevc.refusedTags, isEmpty);
      expect(find(sut, 'av1').ranges, isNot(contains(VideoRangeType.dovi)));
      expect(sut.audioCodecs, containsAll(['eac3', 'dts']));
      expect(sut.audioCodecs, isNot(contains('truehd')));
      expect(sut.hdr, [VideoRangeType.hdr10, VideoRangeType.hlg, VideoRangeType.dovi]);
    });

    test('refuses Dolby Vision and DTS where the TV has neither', () {
      final sut = webosCapabilities(const WebosFacts(panelWidth: 3840, hasHdr: true));
      final hevc = find(sut, 'hevc');

      expect(hevc.ranges, isNot(contains(VideoRangeType.dovi)));
      expect(hevc.refusedTags, ['dvh1', 'dvhe']);
      expect(sut.audioCodecs, isNot(contains('dts')));
      expect(sut.hdr, [VideoRangeType.hdr10, VideoRangeType.hlg]);
    });

    test('gives a small screen neither 4K nor HDR', () {
      final sut = webosCapabilities(const WebosFacts(panelWidth: 1920));

      for (final video in sut.video) {
        expect((video.maxWidth, video.maxHeight), (1920, 1080), reason: video.codec);
        expect(video.ranges, [VideoRangeType.sdr], reason: video.codec);
      }
      expect(find(sut, 'h264').maxLevel, 42);
      expect(sut.hdr, isEmpty);
    });

    test('gives an 8K screen 8K, where every such TV decodes it', () {
      final sut = webosCapabilities(const WebosFacts(panelWidth: 7680, hasHdr: true));

      expect(find(sut, 'hevc').maxWidth, 7680);
      expect(find(sut, 'av1').maxWidth, 7680);
      expect(find(sut, 'vp9').maxWidth, 3840);
      expect(find(sut, 'h264').maxWidth, 3840);
    });

    test('takes no higher level of HEVC than LG promises for the size of the screen', () {
      int? findLevel(int width) => find(webosCapabilities(WebosFacts(panelWidth: width)), 'hevc').maxLevel;

      expect([1920, 3840, 7680].map(findLevel), [123, 153, 183]);
    });

    test('takes HDR for granted on a 4K screen, and nothing else', () {
      expect(webosCapabilities(const WebosFacts(panelWidth: 3840)).hdr, [VideoRangeType.hdr10, VideoRangeType.hlg]);
      expect(webosCapabilities(const WebosFacts()).hdr, isEmpty);
    });

    test('plays old codecs in 8 bits and SDR, on every screen', () {
      final sut = webosCapabilities(oled);

      for (final codec in ['h264', 'vp8', 'mpeg2video']) {
        expect(find(sut, codec).maxBitDepth, 8, reason: codec);
        expect(find(sut, codec).ranges, [VideoRangeType.sdr], reason: codec);
      }
    });

    test('says whether the TV told it', () {
      expect(webosCapabilities(oled).isReported, isTrue);
      expect(webosCapabilities(const WebosFacts()).isReported, isFalse);
    });
  });
}
