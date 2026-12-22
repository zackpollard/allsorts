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

/// Samsung TVs from 2021. Measured on The Frame 2021 where docs/design.md says so,
/// otherwise from Samsung's published list. DTS and TrueHD play without sound, and
/// the public player accepts HLS only as MPEG-TS.
const tizenCapabilities = PlaybackCapabilities(
  containers: ['mkv', 'mp4', 'm4v', 'mov', 'ts', 'mpegts', 'm2ts', 'webm', 'avi'],
  video: [
    VideoSupport(codec: 'h264', maxLevel: 51),
    VideoSupport(codec: 'hevc', maxBitDepth: 10, maxLevel: 183, ranges: _hdr),
    VideoSupport(codec: 'av1', maxBitDepth: 10, ranges: _hdr),
    VideoSupport(codec: 'vp9', maxBitDepth: 10, ranges: _hdr),
    VideoSupport(codec: 'mpeg2video', maxWidth: 1920, maxHeight: 1080),
    VideoSupport(codec: 'mpeg4', maxWidth: 1920, maxHeight: 1080),
    VideoSupport(codec: 'vc1', maxWidth: 1920, maxHeight: 1080),
  ],
  audioCodecs: ['aac', 'ac3', 'eac3', 'mp3', 'mp2', 'flac', 'opus', 'vorbis', 'pcm_s16le', 'pcm_s24le'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264', 'hevc'],
  segmentAudioCodecs: ['aac', 'ac3', 'eac3', 'mp3'],
  canSeekGrowing: true,
);
