import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// What the app finds out about an iPhone of the last years.
const iphone = PlaybackCapabilities(
  containers: ['mp4', 'm4v', 'mov'],
  video: [
    VideoSupport(
      codec: 'h264',
      maxWidth: 4096,
      maxHeight: 2304,
      isUprightShown: true,
      maxLevel: 52,
      profiles: ['Constrained Baseline', 'Baseline', 'Main', 'Constrained High', 'High'],
      isInterlacedShown: false,
    ),
    VideoSupport(
      codec: 'hevc',
      maxWidth: 4096,
      maxHeight: 2304,
      isUprightShown: true,
      maxBitDepth: 10,
      ranges: _everyRange,
      refusedTags: ['hev1', 'dvhe'],
      profiles: ['Main', 'Main 10'],
      isInterlacedShown: false,
    ),
    VideoSupport(
      codec: 'av1',
      maxWidth: 4096,
      maxHeight: 2304,
      isUprightShown: true,
      maxBitDepth: 10,
      ranges: _everyRange,
      isInterlacedShown: false,
    ),
  ],
  audioCodecs: ['aac', 'ac3', 'eac3', 'alac', 'flac', 'opus', 'mp3', 'pcm_s16le', 'pcm_s24le'],
  segmentFormat: SegmentFormat.fmp4,
  segmentVideoCodecs: ['h264', 'hevc', 'av1'],
  segmentAudioCodecs: ['aac', 'ac3', 'eac3', 'alac', 'flac', 'opus'],
  maxAudioChannels: 8,
  audioContainers: ['mp3', 'flac', 'm4a', 'm4b', 'mp4', 'aac', 'wav', 'aiff', 'ogg', 'opus', 'ac3', 'eac3'],
  canSeekGrowing: true,
);

/// What the app finds out about an Android phone with a screen for Dolby Vision, and no decoder for the sound of discs.
const androidPhone = PlaybackCapabilities(
  containers: ['mkv', 'webm', 'mp4', 'm4v', 'mov', '3gp', 'ts', 'mpegts', 'avi', 'mpeg', 'mpg', 'vob', 'flv'],
  video: [
    VideoSupport(codec: 'h264', isUprightShown: true, maxLevel: 52, profiles: ['Baseline', 'Main', 'High']),
    VideoSupport(
      codec: 'hevc',
      isUprightShown: true,
      maxBitDepth: 10,
      ranges: [VideoRangeType.sdr, VideoRangeType.hdr10, VideoRangeType.hdr10Plus, VideoRangeType.hlg],
      rangesInFiles: [
        VideoRangeType.doviWithHDR10,
        VideoRangeType.doviWithHDR10Plus,
        VideoRangeType.doviWithHLG,
        VideoRangeType.doviWithSDR,
        VideoRangeType.dovi,
      ],
      profiles: ['Main', 'Main 10'],
    ),
    VideoSupport(codec: 'vp9', isUprightShown: true),
  ],
  audioCodecs: ['aac', 'mp3', 'flac', 'opus', 'vorbis', 'pcm_s16le'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264', 'hevc'],
  segmentAudioCodecs: ['aac', 'mp3'],
  maxAudioChannels: 8,
  audioContainers: ['mp3', 'flac', 'm4a', 'm4b', 'mp4', 'aac', 'ogg', 'opus', 'mka', 'webm', 'wav'],
  canSeekGrowing: true,
);

const _everyRange = [
  VideoRangeType.sdr,
  VideoRangeType.hdr10,
  VideoRangeType.hdr10Plus,
  VideoRangeType.hlg,
  VideoRangeType.doviWithHDR10,
  VideoRangeType.doviWithHDR10Plus,
  VideoRangeType.doviWithHLG,
  VideoRangeType.doviWithSDR,
  VideoRangeType.dovi,
];
