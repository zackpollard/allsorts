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
}
