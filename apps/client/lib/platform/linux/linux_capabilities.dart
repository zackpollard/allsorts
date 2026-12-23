import 'package:core/core.dart';

/// What any computer of the last fifteen years plays, even without help from its graphics chip. There is no player yet
/// that could say more.
const linuxCapabilities = PlaybackCapabilities(
  containers: ['mkv', 'mp4', 'm4v', 'mov', 'ts', 'mpegts'],
  video: [VideoSupport(codec: 'h264', maxWidth: 1920, maxHeight: 1080, maxLevel: 42)],
  audioCodecs: ['aac', 'mp3'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac', 'mp3'],
  maxAudioChannels: 2,
  audioContainers: ['mp3', 'm4a', 'm4b', 'aac'],
);
