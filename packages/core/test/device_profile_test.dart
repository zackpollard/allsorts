import 'dart:convert';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

const _capabilities = PlaybackCapabilities(
  containers: ['mkv'],
  video: [VideoSupport(codec: 'h264')],
  audioCodecs: ['aac', 'ac3', 'eac3'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac', 'ac3', 'eac3'],
  surroundCodec: 'ac3',
);

MediaStream _sound({int? channels, String codec = 'dts'}) =>
    MediaStream.of(type: MediaStreamType.audio, codec: codec, channels: channels);

void main() {
  for (final (name, channels, choices, codecs) in [
    ('surround sound goes to a codec that receivers take', 6, const ConversionChoices(), 'ac3,aac,eac3'),
    ('more channels than that do too', 8, const ConversionChoices(), 'ac3,aac,eac3'),
    ('stereo does not', 2, const ConversionChoices(), 'aac,ac3,eac3'),
    ('sound of an unknown kind does not', null, const ConversionChoices(), 'aac,ac3,eac3'),
    ('surround sound that becomes stereo does not', 6, const ConversionChoices(maxAudioChannels: 2), 'aac,ac3,eac3'),
    ('what someone chose comes first', 6, const ConversionChoices(audioCodec: 'eac3'), 'eac3,aac,ac3'),
    ('no choice is written as an empty one', 6, const ConversionChoices(audioCodec: ''), 'ac3,aac,eac3'),
  ]) {
    test(name, () {
      final [video, music] = mapDeviceProfile(
        _capabilities,
        maxBitrate: 8000000,
        audio: _sound(channels: channels),
        choices: choices,
      ).transcodingProfiles;

      expect(video.audioCodec, codecs);
      expect((music.audioCodec, music.maxAudioChannels), ('aac', '2'));
    });
  }

  for (final (name, choices, isPlayed, limit) in [
    ('a limit for converted sound leaves the rest alone', const ConversionChoices(maxAudioChannels: 2), true, '6'),
    (
      'a limit for all sound has it converted',
      const ConversionChoices(maxAudioChannels: 2, areChannelsForAll: true),
      false,
      '2',
    ),
    ('without a limit there is nothing to hold for all', const ConversionChoices(areChannelsForAll: true), true, '6'),
  ]) {
    test(name, () {
      final profile = mapDeviceProfile(_capabilities, maxBitrate: 8000000, choices: choices);

      final rule = profile.codecProfiles.singleWhere((rule) => rule.type == CodecType.videoAudio);
      expect(rule.conditions.single.value, limit);
      expect(canPlaySound(_sound(codec: 'ac3', channels: 6), _capabilities, choices: choices), isPlayed);
    });
  }

  group('a player that wants its pieces in fMP4', () {
    const sut = PlaybackCapabilities(
      containers: ['mp4'],
      video: [VideoSupport(codec: 'h264')],
      audioCodecs: ['aac'],
      segmentFormat: SegmentFormat.fmp4,
      segmentVideoCodecs: ['h264'],
      segmentAudioCodecs: ['aac'],
    );

    for (final (video, isLive, container) in [('a film', false, 'mp4'), ('a channel', true, 'ts')]) {
      test('gets $video in $container', () {
        final [profile, _] = mapDeviceProfile(sut, maxBitrate: 8000000, isLive: isLive).transcodingProfiles;

        expect((profile.container, profile.protocol), (container, MediaStreamProtocol.hls));
      });
    }
  });

  group('interlaced pictures', () {
    const without = PlaybackCapabilities(
      containers: ['mp4'],
      video: [VideoSupport(codec: 'h264', isInterlacedShown: false)],
      audioCodecs: ['aac'],
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: ['h264'],
      segmentAudioCodecs: ['aac'],
    );
    MediaSourceInfo newVideo({bool? isInterlaced}) => MediaSourceInfo.of(
      mediaStreams: [MediaStream.of(type: MediaStreamType.video, codec: 'h264', isInterlaced: isInterlaced)],
    );
    Iterable<ProfileCondition> findRules(PlaybackCapabilities capabilities) =>
        mapDeviceProfile(capabilities, maxBitrate: 8000000).codecProfiles
            .expand((rule) => rule.conditions)
            .where((rule) => rule.property == ProfileConditionValue.isInterlaced);

    test('are converted where the player would show them as they are', () {
      final rule = findRules(without).single;

      expect((rule.condition, rule.value, rule.isRequired), (ProfileConditionType.notEquals, 'true', false));
      expect(canPlayPicture(newVideo(isInterlaced: true), without), isFalse);
      expect(canPlayPicture(newVideo(isInterlaced: false), without), isTrue);
      expect(canPlayPicture(newVideo(), without), isTrue);
    });

    test('are nothing that other players say a word about', () {
      expect(findRules(_capabilities), isEmpty);
      expect(canPlayPicture(newVideo(isInterlaced: true), _capabilities), isTrue);
    });
  });

  group('a video that stands on its side', () {
    PlaybackCapabilities newDevice({required bool isUprightShown}) => PlaybackCapabilities(
      containers: const ['mp4'],
      video: [
        VideoSupport(
          codec: 'h264',
          maxWidth: 1920,
          maxHeight: 1080,
          isUprightShown: isUprightShown,
          rates: const [(above: 0, perSecond: 60), (above: 1280, perSecond: 30)],
        ),
      ],
      audioCodecs: const ['aac'],
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: const ['h264'],
      segmentAudioCodecs: const ['aac'],
    );
    MediaStream newVideo(int? width, int? height, {double rate = 25}) => MediaStream.of(
      type: MediaStreamType.video,
      codec: 'h264',
      width: width,
      height: height,
      referenceFrameRate: rate,
    );
    bool isShown(MediaStream video, {bool isUprightShown = true}) =>
        canPlayPicture(MediaSourceInfo.of(mediaStreams: [video]), newDevice(isUprightShown: isUprightShown));

    for (final (width, height, rate, isPlayed) in [
      (1080, 1920, 25.0, true),
      (1920, 1080, 25.0, true),
      (1080, 2340, 25.0, false),
      (1088, 1920, 25.0, false),
      (1920, 1200, 25.0, false),
      (1080, 1920, 60.0, false),
      (720, 1280, 60.0, true),
      (1080, 1080, 60.0, true),
      (null, 1920, 25.0, false),
      (1080, null, 25.0, true),
    ]) {
      test('$width x $height with $rate pictures a second is ${isPlayed ? '' : 'not '}played as it is', () {
        expect(isShown(newVideo(width, height, rate: rate)), isPlayed);
      });
    }

    test('is converted where the decoder takes none, to what it always was', () {
      expect(isShown(newVideo(1080, 1920), isUprightShown: false), isFalse);
      String describe({required bool isUprightShown, MediaStream? video}) =>
          jsonEncode(mapDeviceProfile(newDevice(isUprightShown: isUprightShown), maxBitrate: 8000000, video: video));

      final before = describe(isUprightShown: false, video: newVideo(1080, 1920));
      expect(before, describe(isUprightShown: false, video: newVideo(1920, 1080)));
      expect(before, describe(isUprightShown: true, video: newVideo(1920, 1080)));
      expect(describe(isUprightShown: false), describe(isUprightShown: true));
    });

    test('has the limits of the decoder the other way round, also for what the server makes of it', () {
      final rules = mapDeviceProfile(
        newDevice(isUprightShown: true),
        maxBitrate: 8000000,
        video: newVideo(2160, 3840),
      ).codecProfiles.where((rule) => rule.type == CodecType.video);

      String describe(ProfileCondition rule) => '${rule.property?.value} ${rule.value}';
      expect(rules.first.conditions.map(describe), containsAll(['Width 1080', 'Height 1920']));
      expect(rules.skip(1).map((rule) => rule.applyConditions.map(describe).single), ['Height 1', 'Height 1281']);
    });

    test('is no longer than someone wants all of them to be', () {
      List<String?> limits(MediaStream video) {
        final rules = mapDeviceProfile(
          newDevice(isUprightShown: true),
          maxBitrate: 8000000,
          video: video,
          choices: const ConversionChoices(maxWidth: 1280, isWidthForAll: true),
        ).codecProfiles.first.conditions;
        return [
          for (final side in [ProfileConditionValue.width, ProfileConditionValue.height])
            rules.firstWhere((rule) => rule.property == side).value,
        ];
      }

      expect(limits(newVideo(1080, 1920)), ['1080', '1280']);
      expect(limits(newVideo(1920, 1080)), ['1280', '1080']);
    });
  });

  group('a receiver that decodes', () {
    const passing = PlaybackCapabilities(
      containers: ['mkv'],
      video: [VideoSupport(codec: 'h264')],
      audioCodecs: ['aac', 'eac3'],
      passedOn: {'ac3': 6, 'eac3': 8, 'truehd': 8},
      maxAudioChannels: 2,
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: ['h264'],
      segmentAudioCodecs: ['aac', 'ac3'],
      surroundCodec: 'ac3',
    );

    test('takes more channels than the device does by itself', () {
      final profile = mapDeviceProfile(passing, maxBitrate: 8000000, audio: _sound(channels: 8));

      expect(profile.directPlayProfiles.first.audioCodec, 'aac,eac3,ac3,truehd');
      expect(
        [
          for (final rule in profile.codecProfiles.where((rule) => rule.type == CodecType.videoAudio))
            (rule.codec, rule.conditions.single.value),
        ],
        [('aac', '2'), ('ac3', '6'), ('eac3', '8'), ('truehd', '8')],
      );
      expect(profile.transcodingProfiles.first.audioCodec, 'ac3,aac');
      expect(profile.transcodingProfiles.first.maxAudioChannels, '6');
    });

    for (final (codec, channels, choices, isPlayed) in [
      ('truehd', 8, const ConversionChoices(), true),
      ('ac3', 8, const ConversionChoices(), false),
      ('aac', 6, const ConversionChoices(), false),
      ('dts', 2, const ConversionChoices(), false),
      ('truehd', 8, const ConversionChoices(maxAudioChannels: 2, areChannelsForAll: true), false),
    ]) {
      test('${isPlayed ? 'gets' : 'does not get'} $codec with $channels channels', () {
        expect(
          canPlaySound(
            _sound(codec: codec, channels: channels),
            passing,
            choices: choices,
          ),
          isPlayed,
        );
      });
    }

    test('does not decode what someone wants converted to a codec of the device', () {
      const choices = ConversionChoices(audioCodec: 'aac');
      final [video, _] = mapDeviceProfile(
        passing,
        maxBitrate: 8000000,
        audio: _sound(channels: 6),
        choices: choices,
      ).transcodingProfiles;

      expect((video.audioCodec, video.maxAudioChannels), ('aac,ac3', '2'));
    });
  });
}
