import 'package:core/core.dart';

/// What every Android TV has to play, by the rules Google has for its makers. There is no player yet that could ask the
/// device for more.
const androidCapabilities = PlaybackCapabilities(
  containers: ['mkv', 'mp4', 'm4v', 'mov', 'ts', 'mpegts'],
  video: [VideoSupport(codec: 'h264', maxWidth: 1920, maxHeight: 1080, maxLevel: 42)],
  audioCodecs: ['aac', 'mp3'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac', 'mp3'],
  maxAudioChannels: 2,
  audioContainers: ['mp3', 'm4a', 'm4b', 'aac'],
);
