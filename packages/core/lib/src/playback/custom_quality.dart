import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';
import 'device_profile.dart';

/// A quality that somebody has put together. What is null is left as it is.
class CustomQuality {
  const CustomQuality({this.codec, this.lines, this.most});

  /// What [write] made. Null for anything else.
  static CustomQuality? read(String text) => switch (text.split('/')) {
    [_mark, final codec, final lines, final most] => CustomQuality(
      codec: codec == _asItIs ? null : codec,
      lines: int.tryParse(lines),
      most: int.tryParse(most),
    ),
    _ => null,
  };

  static const _mark = 'custom';
  static const _asItIs = '-';

  /// By the names of servers: `h264`, `hevc` or `av1`.
  final String? codec;

  /// The picture fits onto a screen of 16 to 9 with so many of them, such as 1080. See [fitScreen].
  final int? lines;

  /// No more than so many bits a second, for the picture and the sound together.
  final int? most;

  /// How wide that screen is. Always even, as servers want it.
  int? get width => switch (lines) {
    final int lines => (lines * 16 / 9 / 2).ceil() * 2,
    null => null,
  };

  bool get isEmpty => codec == null && lines == null && most == null;

  CustomQuality withoutCodec() => CustomQuality(lines: lines, most: most);

  /// Whether [file] is all of that already, so that nothing has to be made of it. What nobody knows of it is not.
  /// [mostNow] is for a line that carries less than was chosen.
  bool isMetBy(MediaSourceInfo file, {int? mostNow}) {
    final video = file.videoStream;
    final (width, most, bitrate) = (this.width, this.most, file.bitrate);
    return video != null &&
        (codec == null || codec == video.codec?.toLowerCase()) &&
        (width == null || fitsScreen(video, width)) &&
        (most == null || (bitrate != null && bitrate <= most)) &&
        (mostNow == null || bitrate == null || bitrate <= mostNow);
  }

  String write() => [_mark, codec ?? _asItIs, lines ?? _asItIs, most ?? _asItIs].join('/');

  @override
  bool operator ==(Object other) =>
      other is CustomQuality && other.codec == codec && other.lines == lines && other.most == most;

  @override
  int get hashCode => Object.hash(codec, lines, most);

  @override
  String toString() => write();
}
