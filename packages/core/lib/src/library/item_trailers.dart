import 'package:jellyfin_api/jellyfin_api.dart';

/// A video on YouTube, however its address was written.
class YouTubeVideo {
  const YouTubeVideo(this.id);

  static final _id = RegExp(r'^[\w-]+$');
  static const _folders = {'embed', 'v', 'shorts', 'live'};

  /// Null for any other address.
  static YouTubeVideo? tryParse(String? address) {
    final uri = Uri.tryParse(address ?? '');
    final path = uri?.pathSegments ?? const [];
    final id = switch (uri?.host.replaceFirst(RegExp(r'^(www|m)\.'), '')) {
      'youtu.be' => path.firstOrNull,
      'youtube.com' ||
      'youtube-nocookie.com' => path.length > 1 && _folders.contains(path.first) ? path[1] : uri!.queryParameters['v'],
      _ => null,
    };
    return id != null && _id.hasMatch(id) ? YouTubeVideo(id) : null;
  }

  final String id;

  Uri get page => Uri.https('www.youtube.com', 'watch', {'v': id});

  /// Quick to type on a phone.
  String get shortAddress => 'youtu.be/$id';
}

extension ItemTrailers on BaseItemDto {
  /// Whether the server has one to play.
  bool get hasTrailer => (localTrailerCount ?? 0) > 0;

  /// Null when none of the links leads there.
  YouTubeVideo? get youTubeTrailer =>
      remoteTrailers.map((trailer) => YouTubeVideo.tryParse(trailer.url)).nonNulls.firstOrNull;
}
