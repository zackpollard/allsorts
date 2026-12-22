import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

const _fullHdHeight = 800;
const _ultraHdWidth = 3000;

/// `1:05:09`, or `5:09` below an hour.
String formatClock(Duration duration) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final minutes = duration.inMinutes % 60;
  final seconds = pad(duration.inSeconds % 60);
  return duration.inHours == 0 ? '$minutes:$seconds' : '${duration.inHours}:${pad(minutes)}:$seconds';
}

/// `1h 42m`, or `42m` below an hour.
String formatRuntime(Duration duration) {
  final minutes = duration.inMinutes;
  return minutes < 60 ? '${minutes < 1 ? 1 : minutes}m' : '${minutes ~/ 60}h ${minutes % 60}m';
}

/// The short facts under a title, leaving out whatever is unknown.
List<String> formatFacts(BaseItemDto item) {
  final video = item.mediaStreams.where((stream) => stream.type == MediaStreamType.video).firstOrNull;
  final rating = item.communityRating;
  return [
    ?item.episodeCode,
    if (item.productionYear case final int year) '$year',
    if (item.runtime case final Duration runtime when item.isPlayable) formatRuntime(runtime),
    ?item.officialRating,
    if (rating != null && rating > 0) '★ ${rating.toStringAsFixed(1)}',
    if (video != null) ?formatResolution(video),
    if (video != null && video.videoRange == VideoRange.hdr) 'HDR',
  ];
}

String? formatResolution(MediaStream video) {
  final width = video.width ?? 0;
  final height = video.height ?? 0;
  if (width == 0 || height == 0) {
    return null;
  }

  if (width >= _ultraHdWidth) {
    return '4K';
  }

  // Wide films are cropped, so the width counts as much as the height.
  return width >= 1900 || height > _fullHdHeight ? '1080p' : (width >= 1200 ? '720p' : 'SD');
}
