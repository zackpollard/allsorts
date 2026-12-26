import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'phones.dart';

/// Takes AV1 in fMP4 and everything else in TS, as Android and mpv do.
final _android = PlaybackCapabilities(
  containers: androidPhone.containers,
  video: [
    ...androidPhone.video,
    const VideoSupport(codec: 'av1', ranges: [VideoRangeType.sdr], rangesInFiles: [VideoRangeType.doviWithHDR10]),
  ],
  audioCodecs: androidPhone.audioCodecs,
  segmentFormat: androidPhone.segmentFormat,
  segmentVideoCodecs: androidPhone.segmentVideoCodecs,
  fmp4VideoCodecs: const ['av1'],
  segmentAudioCodecs: androidPhone.segmentAudioCodecs,
);

MediaSourceInfo _file({
  String codec = 'h264',
  int? width = 1920,
  int? height = 1080,
  int? bitrate = 8000000,
  num rate = 24,
  bool isChannel = false,
}) => MediaSourceInfo({
  'Id': 'film',
  'Container': 'mkv',
  'Bitrate': bitrate,
  'RunTimeTicks': isChannel ? null : 36000000000,
  'IsInfiniteStream': isChannel,
  'LiveStreamId': isChannel ? 'tuner' : null,
  'SupportsDirectPlay': false,
  'MediaStreams': [
    {
      'Type': 'Video',
      'Index': 0,
      'Codec': codec,
      'Width': width,
      'Height': height,
      'BitRate': bitrate,
      'ReferenceFrameRate': rate,
    },
    {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'Channels': 2},
  ],
});

class _TestContext {
  _TestContext({PlaybackCapabilities? device, UserPolicy? policy, DevicePreferences? own}) {
    sut = PlaybackPlanner(
      client: server.client(),
      findCapabilities: () => device ?? _android,
      findPolicy: () => policy,
      device: own,
    );
  }

  final server = FakeServer();
  late final PlaybackPlanner sut;

  /// What is asked for, and where the answer leads to.
  Future<({Map<String, Object?> asked, Map<String, String> address})> plan(
    MediaSourceInfo file, {
    required CustomQuality? custom,
    Delivery delivery = Delivery.converted,
    int maxBitrate = 120000000,
  }) async {
    server.answers['POST /Items/film/PlaybackInfo'] = {
      'MediaSources': [
        {...file.json, 'TranscodingUrl': '/videos/film/master.m3u8?SegmentContainer=ts&VideoBitrate=200000000'},
      ],
      'PlaySessionId': 'session',
    };
    final plan = await sut.plan(
      PlaybackRequest(
        itemId: 'film',
        source: file,
        audioIndex: 1,
        subtitleIndex: null,
        maxBitrate: maxBitrate,
        delivery: delivery,
        custom: custom,
      ),
    );
    return (asked: server.requests.last.body! as Map<String, Object?>, address: plan.uri.queryParameters);
  }

  static Map<String, Object?> video(Map<String, Object?> asked) =>
      ((asked['DeviceProfile']! as Map)['TranscodingProfiles'] as List<Object?>).first! as Map<String, Object?>;
}

void main() {
  group('writing it down', () {
    for (final (quality, text) in const [
      (Quality.best, 'none'),
      (Quality.automatic, 'automatic'),
      (Quality.upTo(8000000), '8000000'),
      (Quality.custom(CustomQuality(codec: 'av1', lines: 1080, most: 3000000)), 'custom/av1/1080/3000000'),
      (Quality.custom(CustomQuality(lines: 720)), 'custom/-/720/-'),
      (Quality.custom(CustomQuality()), 'custom/-/-/-'),
    ]) {
      test('writes $text and reads the same again', () {
        expect(quality.write(), text);
        expect(Quality.read(text), quality);
      });
    }

    for (final text in ['', 'best', 'custom', 'custom/av1/1080', 'custom/av1/1080/3000000/more', 'other/av1/1080/3']) {
      test('does not make anything of "$text"', () => expect(Quality.read(text), isNull));
    }

    test('keeps what was chosen before there was a codec', () {
      final store = MemoryStore()..values['max_bitrate'] = '8000000';

      expect(DevicePreferences(store).quality.value, const Quality.upTo(8000000));
    });

    test('is not the same as a limit with as many bits', () {
      const custom = Quality.custom(CustomQuality(most: 8000000));

      expect(custom.most, 8000000);
      expect(custom, isNot(const Quality.upTo(8000000)));
    });
  });

  group('isMetBy', () {
    for (final (name, custom, file, isMet) in [
      ('nothing in particular', const CustomQuality(), _file(), true),
      ('the codec it has', const CustomQuality(codec: 'h264'), _file(), true),
      ('another codec', const CustomQuality(codec: 'hevc'), _file(), false),
      ('as many lines as it has', const CustomQuality(lines: 1080), _file(), true),
      ('fewer lines', const CustomQuality(lines: 720), _file(), false),
      ('fewer lines than an upright one', const CustomQuality(lines: 720), _file(width: 1080, height: 1920), false),
      ('as many as an upright one', const CustomQuality(lines: 1080), _file(width: 1080, height: 1920), true),
      ('more lines than a wide film', const CustomQuality(lines: 1080), _file(height: 804), true),
      ('fewer than an old film is high', const CustomQuality(lines: 720), _file(width: 1280, height: 960), false),
      ('a size, of a file that does not say its own', const CustomQuality(lines: 720), _file(width: null), false),
      ('more bits', const CustomQuality(most: 10000000), _file(), true),
      ('fewer bits', const CustomQuality(most: 3000000), _file(), false),
      (
        'a bitrate, of a file that does not say its own',
        const CustomQuality(most: 3000000),
        _file(bitrate: null),
        false,
      ),
    ]) {
      test('${isMet ? 'has' : 'does not have'} $name', () => expect(custom.isMetBy(file), isMet));
    }

    test('has more bits than the line carries', () {
      expect(const CustomQuality(codec: 'h264').isMetBy(_file(), mostNow: 4000000), isFalse);
    });

    test('has no picture', () {
      expect(const CustomQuality().isMetBy(const MediaSourceInfo({'MediaStreams': <Object?>[]})), isFalse);
    });
  });

  group('what a device can have', () {
    for (final (name, device, isLive, codecs) in [
      ('an iPhone', iphone, false, ['h264', 'hevc', 'av1']),
      ('an Android phone', _android, false, ['h264', 'hevc', 'av1']),
      ('a phone without AV1', androidPhone, false, ['h264', 'hevc']),
      ('a channel on an iPhone', iphone, true, ['h264', 'hevc']),
      ('a channel on an Android phone', _android, true, ['h264', 'hevc']),
    ]) {
      test('of $name', () => expect(device.listCodecs(isLive: isLive), codecs));
    }
  });

  group('findCustom', () {
    const wanted = CustomQuality(codec: 'av1', lines: 1080, most: 3000000);
    const rest = CustomQuality(lines: 1080, most: 3000000);

    test('is what somebody wants', () => expect(_TestContext().sut.findCustom(wanted, _file()), wanted));

    test('goes without a codec that this device does not play', () {
      expect(_TestContext(device: androidPhone).sut.findCustom(wanted, _file()), rest);
    });

    test('goes without AV1 where a channel is on', () {
      expect(_TestContext().sut.findCustom(wanted, _file(isChannel: true)), rest);
    });

    test('is nothing for somebody whom the server converts nothing for', () {
      final ctx = _TestContext(policy: const UserPolicy({'EnableVideoPlaybackTranscoding': false}));

      expect(ctx.sut.findCustom(wanted, _file()), isNull);
    });

    test('is nothing where nobody wants anything', () {
      final ctx = _TestContext();

      expect(ctx.sut.findCustom(null, _file()), isNull);
      expect(ctx.sut.findCustom(wanted, null), isNull);
    });

    test('goes without a codec that was too slow for a picture no larger', () {
      final ctx = _TestContext();
      ctx.sut.slowCodecs.note('av1', _file(), custom: wanted);

      expect(ctx.sut.findCustom(wanted, _file()), rest);
      expect(ctx.sut.findCustom(wanted, _file(width: 3840, height: 2160)), rest);
      expect(ctx.sut.findCustom(wanted, _file(rate: 60)), rest);
      expect(ctx.sut.findCustom(wanted, _file(width: 1280, height: 720)), wanted, reason: 'that is less work');
      const smaller = CustomQuality(codec: 'av1', lines: 720);
      expect(ctx.sut.findCustom(smaller, _file()), smaller, reason: 'so is that');
      const other = CustomQuality(codec: 'hevc', lines: 1080);
      expect(ctx.sut.findCustom(other, _file()), other);
    });

    test('has the codec once more after somebody asked for it', () {
      final ctx = _TestContext();
      ctx.sut.slowCodecs
        ..note('av1', _file(), custom: wanted)
        ..forget('av1');

      expect(ctx.sut.findCustom(wanted, _file()), wanted);
    });

    test('goes without the codec after somebody asked for another one', () {
      final ctx = _TestContext();
      ctx.sut.slowCodecs
        ..note('av1', _file(), custom: wanted)
        ..forget('hevc')
        ..forget(null);

      expect(ctx.sut.findCustom(wanted, _file()), rest);
    });
  });

  group('what the server is asked for', () {
    test('names the codec first and never alone, so that the switches of the owner hold', () async {
      final ctx = _TestContext();

      final (:asked, :address) = await ctx.plan(_file(), custom: const CustomQuality(codec: 'hevc'));

      expect(_TestContext.video(asked)['VideoCodec'], 'hevc,h264');
      expect(_TestContext.video(asked)['Container'], 'ts');
      expect(address['SegmentContainer'], 'ts');
    });

    test('has all of it in fMP4 for a codec that comes in nothing else', () async {
      final ctx = _TestContext();

      final (:asked, address: _) = await ctx.plan(_file(), custom: const CustomQuality(codec: 'av1'));

      final video = _TestContext.video(asked);
      expect(video['VideoCodec'], 'av1,h264,hevc');
      expect(video['Container'], 'mp4');
      expect((video['AudioCodec']! as String).split(','), isNot(contains('mp3')));
    });

    test('leaves the sound as it is and rules out the picture', () async {
      final (:asked, address: _) = await _TestContext().plan(_file(), custom: const CustomQuality(codec: 'hevc'));

      expect(asked, containsPair('AllowVideoStreamCopy', false));
      expect(asked, containsPair('AllowAudioStreamCopy', true));
    });

    test('has the size in the address, instead of the one that is set for everything', () async {
      final own = DevicePreferences(MemoryStore())
        ..maxConvertedWidth.value = 1280
        ..convertedVideoCodec.value = 'h264';
      final ctx = _TestContext(own: own);

      final small = await ctx.plan(_file(), custom: const CustomQuality(codec: 'hevc', lines: 480));
      final whole = await ctx.plan(_file(), custom: const CustomQuality(codec: 'hevc'));

      expect(small.address, allOf(containsPair('MaxWidth', '854'), containsPair('MaxHeight', '480')));
      expect(whole.address, isNot(contains('MaxWidth')));
      expect(_TestContext.video(whole.asked)['VideoCodec'], 'hevc,h264');
    });

    test('has the codec that is set for everything where somebody left it open', () async {
      final own = DevicePreferences(MemoryStore())..convertedVideoCodec.value = 'hevc';

      final (:asked, address: _) = await _TestContext(own: own).plan(_file(), custom: const CustomQuality(lines: 720));

      expect(_TestContext.video(asked)['VideoCodec'], 'hevc,h264');
    });

    test('is what it always is for a file that has all of it', () async {
      final ctx = _TestContext();
      final file = _file(codec: 'av1');
      const custom = CustomQuality(codec: 'av1');

      final own = await ctx.plan(file, custom: custom, delivery: Delivery.original);
      final usual = await ctx.plan(file, custom: null, delivery: Delivery.original);
      final slow = await ctx.plan(file, custom: custom, delivery: Delivery.original, maxBitrate: 3000000);

      expect(_TestContext.video(own.asked)['Container'], _TestContext.video(usual.asked)['Container']);
      expect(_TestContext.video(slow.asked)['Container'], 'mp4', reason: 'it is made after all');
    });

    group('of a channel', () {
      test('comes in TS, where most players find HEVC', () async {
        final (:asked, :address) = await _TestContext().plan(
          _file(isChannel: true),
          custom: const CustomQuality(codec: 'hevc'),
        );

        expect(_TestContext.video(asked)['Container'], 'ts');
        expect(address, containsPair('SegmentContainer', 'ts'));
        expect(address, containsPair('allowVideoStreamCopy', 'false'));
        expect(address, isNot(contains('allowAudioStreamCopy')));
      });

      test('comes in fMP4 for a player that finds HEVC only there', () async {
        final (asked: _, :address) = await _TestContext(
          device: iphone,
        ).plan(_file(isChannel: true), custom: const CustomQuality(codec: 'hevc'));

        expect(address, containsPair('SegmentContainer', 'mp4'));
      });
    });
  });
}
