import 'package:jellyfin_api/jellyfin_api.dart';

import 'player.dart';

enum SegmentFormat {
  ts('ts'),
  fmp4('mp4');

  const SegmentFormat(this.container);

  final String container;
}

class VideoSupport {
  const VideoSupport({
    required this.codec,
    this.maxWidth = 3840,
    this.maxHeight = 2160,
    this.maxBitDepth = 8,
    this.maxLevel,
    this.ranges = const [VideoRangeType.sdr],
  });

  final String codec;
  final int maxWidth;
  final int maxHeight;
  final int maxBitDepth;
  final int? maxLevel;
  final List<VideoRangeType> ranges;
}

/// What a device can play. Each platform supplies one; shared code reads it
/// instead of asking which platform it is on.
class PlaybackCapabilities {
  const PlaybackCapabilities({
    required this.containers,
    required this.video,
    required this.audioCodecs,
    required this.segmentFormat,
    required this.segmentVideoCodecs,
    required this.segmentAudioCodecs,
    this.maxAudioChannels = 6,
    this.audioContainers = const ['mp3', 'flac', 'm4a', 'aac'],
    this.canSeekGrowing = false,
    this.maxStreams,
    this.speeds = const [1],
    this.pictureShapes = const [PictureShape.fit],
  });

  final List<String> containers;
  final List<VideoSupport> video;
  final List<String> audioCodecs;
  final SegmentFormat segmentFormat;

  /// Preferred first: the server converts to the first and copies any of them.
  final List<String> segmentVideoCodecs;
  final List<String> segmentAudioCodecs;
  final int maxAudioChannels;

  /// For music, which has files of its own.
  final List<String> audioContainers;

  /// Whether the player can move around in a video that is still being made, counting from its first piece.
  /// If not, it is opened again instead.
  final bool canSeekGrowing;

  /// The most tracks a file may have, of all kinds together.
  final int? maxStreams;

  /// How fast the player can play, slowest first, where 1 is normal.
  final List<double> speeds;
  final List<PictureShape> pictureShapes;
}
