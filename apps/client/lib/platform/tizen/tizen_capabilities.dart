import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

const _hdr = [
  VideoRangeType.sdr,
  VideoRangeType.hdr10,
  VideoRangeType.hdr10Plus,
  VideoRangeType.hlg,
  // Samsung has no Dolby Vision, but these carry a picture it does understand.
  VideoRangeType.doviWithHDR10,
  VideoRangeType.doviWithHDR10Plus,
  VideoRangeType.doviWithHLG,
  VideoRangeType.doviWithSDR,
];

/// Here the TV passes over what it does not understand.
const _hdrInFiles = [VideoRangeType.doviWithEL, VideoRangeType.doviWithELHDR10Plus, VideoRangeType.doviInvalid];
const _doviTags = ['dvh1', 'dvhe'];

/// Samsung TVs from 2021. Measured on The Frame 2021 where docs/design.md says so,
/// otherwise from Samsung's published list. DTS and TrueHD play without sound, and
/// the public player accepts HLS only as MPEG-TS. It goes silent above twice the speed.
PlaybackCapabilities tizenCapabilities(String platformVersion) => PlaybackCapabilities(
  containers: const ['mkv', 'mp4', 'm4v', 'mov', 'ts', 'mpegts', 'm2ts', 'webm', 'avi'],
  video: const [
    VideoSupport(codec: 'h264', maxLevel: 51),
    VideoSupport(
      codec: 'hevc',
      maxBitDepth: 10,
      maxLevel: 183,
      ranges: _hdr,
      rangesInFiles: _hdrInFiles,
      refusedTags: _doviTags,
    ),
    VideoSupport(codec: 'av1', maxBitDepth: 10, ranges: _hdr),
    VideoSupport(codec: 'vp9', maxBitDepth: 10, ranges: _hdr),
    VideoSupport(codec: 'mpeg2video', maxWidth: 1920, maxHeight: 1080),
    VideoSupport(codec: 'mpeg4', maxWidth: 1920, maxHeight: 1080),
    VideoSupport(codec: 'vc1', maxWidth: 1920, maxHeight: 1080),
  ],
  audioCodecs: const ['aac', 'ac3', 'eac3', 'mp3', 'mp2', 'flac', 'opus', 'vorbis', 'pcm_s16le', 'pcm_s24le'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: const ['h264', 'hevc'],
  segmentAudioCodecs: const ['aac', 'ac3', 'eac3', 'mp3'],
  speeds: const [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2],
  pictureShapes: PictureShape.values,
  maxStreams: _isBefore(platformVersion, _firstWithoutStreamLimit) ? _streamLimit : null,
  canSeekGrowing: true,
);

/// Older TVs refuse files with more tracks than this, as the official app found out.
const _streamLimit = 32;
const _firstWithoutStreamLimit = (major: 6, minor: 5);

/// A version that cannot be read counts as an old one.
bool _isBefore(String version, ({int major, int minor}) other) {
  final numbers = [for (final part in version.split('.')) int.tryParse(part) ?? 0, 0, 0];
  return numbers[0] < other.major || (numbers[0] == other.major && numbers[1] < other.minor);
}
