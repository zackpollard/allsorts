import 'package:jellyfin_api/jellyfin_api.dart';

import 'capabilities.dart';

/// Pictures the server has to draw into the video. Text is drawn by the app.
const imageSubtitleCodecs = ['pgssub', 'dvdsub', 'dvbsub', 'xsub', 'hdmv_pgs_subtitle', 'dvd_subtitle', 'dvb_subtitle'];

/// Describes a device to the server, which then decides how to deliver a video.
DeviceProfile mapDeviceProfile(PlaybackCapabilities capabilities, {required int maxBitrate, bool isLive = false}) {
  ProfileCondition atMost(ProfileConditionValue property, int value) => ProfileCondition.of(
    condition: ProfileConditionType.lessThanEqual,
    property: property,
    value: '$value',
    isRequired: false,
  );

  return DeviceProfile.of(
    maxStreamingBitrate: maxBitrate,
    maxStaticBitrate: maxBitrate,
    directPlayProfiles: [
      DirectPlayProfile.of(
        type: DlnaProfileType.video,
        container: capabilities.containers.join(','),
        videoCodec: capabilities.video.map((video) => video.codec).join(','),
        audioCodec: capabilities.audioCodecs.join(','),
      ),
      DirectPlayProfile.of(
        type: DlnaProfileType.audio,
        container: capabilities.audioContainers.join(','),
        audioCodec: capabilities.audioCodecs.join(','),
      ),
    ],
    transcodingProfiles: [
      TranscodingProfile.of(
        type: DlnaProfileType.video,
        context: EncodingContext.streaming,
        protocol: MediaStreamProtocol.hls,
        container: capabilities.segmentFormat.container,
        videoCodec: capabilities.segmentVideoCodecs.join(','),
        audioCodec: capabilities.segmentAudioCodecs.join(','),
        maxAudioChannels: '${capabilities.maxAudioChannels}',
        breakOnNonKeyFrames: false,
        // A broadcast comes in no faster than it is watched, so waiting for three pieces takes nine seconds.
        minSegments: isLive ? 1 : null,
      ),
      TranscodingProfile.of(
        type: DlnaProfileType.audio,
        context: EncodingContext.streaming,
        protocol: MediaStreamProtocol.hls,
        container: capabilities.segmentFormat.container,
        audioCodec: capabilities.segmentAudioCodecs.first,
        maxAudioChannels: '2',
      ),
    ],
    codecProfiles: [
      for (final video in capabilities.video)
        CodecProfile.of(
          type: CodecType.video,
          codec: video.codec,
          conditions: [
            atMost(ProfileConditionValue.width, video.maxWidth),
            atMost(ProfileConditionValue.height, video.maxHeight),
            atMost(ProfileConditionValue.videoBitDepth, video.maxBitDepth),
            if (video.maxLevel case final int level) atMost(ProfileConditionValue.videoLevel, level),
            ProfileCondition.of(
              condition: ProfileConditionType.equalsAny,
              property: ProfileConditionValue.videoRangeType,
              value: video.ranges.map((range) => range.value).join('|'),
              isRequired: false,
            ),
          ],
        ),
      CodecProfile.of(
        type: CodecType.videoAudio,
        conditions: [atMost(ProfileConditionValue.audioChannels, capabilities.maxAudioChannels)],
      ),
    ],
    subtitleProfiles: [
      SubtitleProfile.of(format: 'vtt', method: SubtitleDeliveryMethod.external),
      for (final codec in imageSubtitleCodecs) SubtitleProfile.of(format: codec, method: SubtitleDeliveryMethod.encode),
    ],
  );
}
