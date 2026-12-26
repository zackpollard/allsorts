import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'phones.dart';
import 'playback_test.dart' as playback;

const _hevc = CustomQuality(codec: 'hevc', lines: 720, most: 3000000);
const _device = PlaybackCapabilities(
  containers: ['mkv', 'mp4'],
  video: [
    VideoSupport(codec: 'h264', maxLevel: 51),
    VideoSupport(codec: 'hevc'),
  ],
  audioCodecs: ['aac', 'ac3'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264', 'hevc'],
  segmentAudioCodecs: ['aac'],
);

class _TestContext extends playback.TestContext {
  _TestContext({super.playbackInfo, super.policy, super.device, super.capabilities = _device})
    : super(video: const {'Codec': 'h264', 'Width': 1920, 'Height': 1080, 'ReferenceFrameRate': 24});

  Future<void> start({CustomQuality? custom = _hevc}) => sut.start(item, maxBitrate: custom?.most, custom: custom);

  /// What the server was asked for last.
  Map<String, Object?> get asked => bodies('/Items/item1/PlaybackInfo').last;

  String get codecs =>
      (((asked['DeviceProfile']! as Map)['TranscodingProfiles'] as List<Object?>).first! as Map)['VideoCodec']!
          as String;

  /// How far the server is with what it makes, in percent of 90 minutes.
  void say({num? percent, num? framerate}) => server.answers['GET /Sessions'] = [
    {
      'TranscodingInfo': {'IsVideoDirect': false, 'CompletionPercentage': percent, 'Framerate': framerate},
    },
  ];

  /// The picture stands still for that long.
  Future<void> stand(Duration time) async {
    for (var waited = Duration.zero; waited < time; waited += const Duration(seconds: 1)) {
      await advance(const Duration(seconds: 1), isMoving: false);
    }
  }
}

void main() {
  test('has the server make what somebody put together', () async {
    final ctx = _TestContext();

    await ctx.start();

    expect(ctx.player.current.isConverted, isTrue);
    expect(ctx.asked, containsPair('MaxStreamingBitrate', 3000000));
    expect(ctx.asked, containsPair('AllowVideoStreamCopy', false));
    expect(ctx.codecs, 'hevc,h264');
    expect(ctx.player.current.uri.queryParameters, containsPair('MaxWidth', '1280'));
    expect(ctx.sut.state.value.quality, const Quality.custom(_hevc));
    expect(ctx.notices, isEmpty, reason: 'nothing is another way than it was wanted');
  });

  test('plays a file that is all of that as it is', () async {
    final ctx = _TestContext();

    await ctx.start(custom: const CustomQuality(codec: 'h264', lines: 1080));

    expect(ctx.player.current.isConverted, isFalse);
    expect(ctx.asked, containsPair('AllowVideoStreamCopy', true));
  });

  test('plays the file as it is for somebody whom the server converts nothing for', () async {
    final ctx = _TestContext(policy: const UserPolicy({'EnableVideoPlaybackTranscoding': false}));

    await ctx.start();

    expect(ctx.player.current.isConverted, isFalse);
  });

  test('has it ready before somebody presses Play', () async {
    final ctx = _TestContext();
    ctx.item.json['MediaSources'] = [
      {...ctx.item.mediaSources.single.json, 'Protocol': 'File'},
    ];

    ctx.sut.askBeforehand(ctx.item, maxBitrate: _hevc.most, custom: _hevc);
    await ctx.settle();
    await ctx.start();

    expect(ctx.bodies('/Items/item1/PlaybackInfo'), hasLength(1));
    expect(ctx.player.current.isConverted, isTrue);
  });

  group('when nothing comes of it', () {
    test('plays the file after a player that refused it, and says so', () async {
      final ctx = _TestContext();
      ctx.player.failures.add('no decoder');

      await ctx.start();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.notices, [PlaybackNotice.deliveryChanged]);
      expect(ctx.sut.state.value.quality, const Quality.custom(_hevc), reason: 'the next video may have it');
    });

    test('plays the file when the server has nothing to offer', () async {
      final ctx = _TestContext();
      final usual = ctx.server.answers['POST /Items/item1/PlaybackInfo'];
      ctx.server.answers['POST /Items/item1/PlaybackInfo'] = Sequence([
        const {'MediaSources': <Object?>[], 'ErrorCode': 'NoCompatibleStream'},
        usual,
      ]);

      await ctx.start();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.notices, [PlaybackNotice.deliveryChanged]);
    });

    test('says that the server is away when it is', () async {
      final ctx = _TestContext(playbackInfo: const ServerUnreachable('gone'));

      await ctx.start();

      expect(ctx.sut.state.value.problem, PlaybackProblem.serverUnreachable);
      expect(ctx.bodies('/Items/item1/PlaybackInfo'), hasLength(1));
    });

    test('tries it again in the next video', () async {
      final ctx = _TestContext();
      ctx.player.failures.add('no decoder');
      await ctx.start();

      await ctx.start();

      expect(ctx.player.current.isConverted, isTrue);
    });
  });

  group('someone who chooses while it plays', () {
    test('gets it from the same place', () async {
      final ctx = _TestContext();
      await ctx.start(custom: null);
      await ctx.advance(const Duration(minutes: 1));

      await ctx.sut.setMaxBitrate(_hevc.most, custom: _hevc);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.player.current.landings, [const Duration(minutes: 1)]);
    });

    test('gets it instead of the way they chose before', () async {
      final ctx = _TestContext();
      await ctx.start(custom: null);
      await ctx.sut.selectDelivery(Delivery.repackaged);

      await ctx.sut.setMaxBitrate(_hevc.most, custom: _hevc);

      expect(ctx.asked, containsPair('AllowVideoStreamCopy', false));
      expect(ctx.sut.chosenDelivery, isNull);
    });

    test('sees the file itself when they want that', () async {
      final ctx = _TestContext();
      await ctx.start();

      await ctx.sut.selectDelivery(Delivery.original);

      expect(ctx.player.current.isConverted, isFalse);
    });

    test('goes back to the best there is', () async {
      final ctx = _TestContext();
      await ctx.start();

      await ctx.sut.setMaxBitrate(null);

      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.sut.state.value.quality, Quality.best);
    });

    test('has another one after the network changed', () async {
      final ctx = _TestContext();
      await ctx.start();

      await ctx.sut.adaptTo((
        chosen: 3000000,
        measured: null,
        automatic: null,
        custom: const CustomQuality(codec: 'h264', most: 3000000),
      ));

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.codecs, 'h264,hevc');
    });

    test('keeps what plays when the other network has the same', () async {
      final ctx = _TestContext();
      await ctx.start();

      await ctx.sut.adaptTo((chosen: _hevc.most, measured: null, automatic: null, custom: _hevc));

      expect(ctx.player.sessions, hasLength(1));
    });
  });

  group('a server that is too slow for the codec', () {
    test('goes on with what it makes by itself, and the app says why', () async {
      final ctx = _TestContext();
      await ctx.start();
      await ctx.advance(const Duration(minutes: 9));
      ctx.say(percent: 10);
      expect(ctx.sut.isCodecSkipped, isFalse);

      await ctx.stand(stallLimit);

      expect(ctx.sut.isCodecSkipped, isTrue);
      expect(ctx.notices, [PlaybackNotice.codecTooSlow]);
      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.codecs, 'h264,hevc');
      expect(ctx.asked, containsPair('MaxStreamingBitrate', 3000000), reason: 'the rest of it is still wanted');
      expect(ctx.player.current.uri.queryParameters, containsPair('MaxWidth', '1280'));
    });

    test('is found out sooner when the picture stops again and again', () async {
      final ctx = _TestContext();
      await ctx.start();
      for (var time = 0; time <= mostDroughts; time++) {
        expect(ctx.notices, isEmpty);
        await ctx.advance(const Duration(seconds: 27));
        ctx.say(percent: (ctx.sut.position.value.inSeconds + 1) / 54);
        await ctx.stand(droughtLimit);
      }

      expect(ctx.notices, [PlaybackNotice.codecTooSlow]);
    });

    test('is not asked for it in the next video, which says so as well', () async {
      final ctx = _TestContext();
      await ctx.start();
      await ctx.advance(const Duration(minutes: 9));
      ctx.say(percent: 10);
      await ctx.stand(stallLimit);

      await ctx.start();

      expect(ctx.codecs, 'h264,hevc');
      expect(ctx.notices, [PlaybackNotice.codecTooSlow, PlaybackNotice.codecTooSlow]);
    });

    test('has the file played as it is where that is all of the rest, and the app says why each time', () async {
      const custom = CustomQuality(codec: 'hevc');
      final ctx = _TestContext();
      await ctx.start(custom: custom);
      await ctx.advance(const Duration(minutes: 9));
      ctx.say(percent: 10);
      await ctx.stand(stallLimit);
      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.sut.isCodecSkipped, isTrue);

      await ctx.start(custom: custom);

      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.notices, [PlaybackNotice.codecTooSlow, PlaybackNotice.codecTooSlow]);
    });

    test('is asked for it once more by somebody who chooses it again', () async {
      final ctx = _TestContext();
      await ctx.start();
      await ctx.advance(const Duration(minutes: 9));
      ctx.say(percent: 10);
      await ctx.stand(stallLimit);

      ctx.sut.tryCodecAgain('hevc');
      await ctx.sut.setMaxBitrate(_hevc.most, custom: _hevc);

      expect(ctx.codecs, 'hevc,h264');
    });

    for (final (name, capabilities, custom) in [
      ('that codec', _device, _hevc),
      ('another one', iphone, const CustomQuality(codec: 'av1', lines: 720)),
    ]) {
      group('while the settings for everything say $name', () {
        late _TestContext ctx;

        setUp(() async {
          ctx = _TestContext(
            capabilities: capabilities,
            device: DevicePreferences(MemoryStore())..convertedVideoCodec.value = 'hevc',
          );
          await ctx.start(custom: custom);
          await ctx.advance(const Duration(minutes: 9));
          ctx.say(percent: 10);
          await ctx.stand(stallLimit);
        });

        test('goes on with what it makes by itself', () {
          expect(ctx.notices, [PlaybackNotice.codecTooSlow]);
          expect(ctx.codecs, startsWith('h264,'));
        });

        test('does that also for somebody who then leaves the codec to it', () async {
          ctx.sut.tryCodecAgain(null);
          await ctx.sut.setMaxBitrate(null, custom: const CustomQuality(lines: 720));

          expect(ctx.codecs, startsWith('h264,'));
        });

        test('takes the one in the settings where that is less work', () async {
          await ctx.sut.setMaxBitrate(null, custom: const CustomQuality(lines: 480));

          expect(ctx.codecs, startsWith('hevc,'));
        });
      });
    }

    test('makes fewer bits of a codec that it would take by itself', () async {
      final ctx = _TestContext();
      await ctx.start(custom: const CustomQuality(codec: 'h264', lines: 720, most: 3000000));
      await ctx.advance(const Duration(minutes: 9));
      ctx.say(percent: 10);

      await ctx.stand(stallLimit);

      expect(ctx.notices, [PlaybackNotice.qualityLowered]);
      expect(ctx.asked['MaxStreamingBitrate'], lessThan(3000000));
    });

    test('is not blamed for a line that is too slow', () async {
      final ctx = _TestContext();
      await ctx.start();
      await ctx.advance(const Duration(minutes: 9));
      ctx.say(percent: 40);

      await ctx.stand(stallLimit);

      expect(ctx.notices, [PlaybackNotice.qualityLowered]);
      expect(ctx.codecs, 'hevc,h264', reason: 'the codec stays, with fewer bits');
      expect(ctx.asked['MaxStreamingBitrate'], lessThan(3000000));
    });

    test('is not blamed while it says nothing', () async {
      final ctx = _TestContext();
      await ctx.start();
      await ctx.advance(const Duration(minutes: 9));

      await ctx.stand(stallLimit);

      expect(ctx.notices, isNot(contains(PlaybackNotice.codecTooSlow)));
    });

    test('is not blamed for what it makes without being told a codec', () async {
      final ctx = _TestContext();
      await ctx.start(custom: const CustomQuality(lines: 720, most: 3000000));
      await ctx.advance(const Duration(minutes: 9));
      ctx.say(percent: 10);

      await ctx.stand(stallLimit);

      expect(ctx.notices, isNot(contains(PlaybackNotice.codecTooSlow)));
    });
  });
}
