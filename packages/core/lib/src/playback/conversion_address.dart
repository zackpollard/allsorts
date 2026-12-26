import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';
import 'capabilities.dart';
import 'device_profile.dart';

/// Where a server has something ready that it makes when it is asked for. All that it needs to know for that is in there, so
/// it says what will come.
class ConversionAddress {
  ConversionAddress(this.text)
    : _facts = {for (final MapEntry(:key, :value) in Uri.parse(text).queryParameters.entries) key.toLowerCase(): value};

  final String text;
  final Map<String, String> _facts;

  int? get videoBitrate => _readNumber('videobitrate');

  int? get audioBitrate => _readNumber('audiobitrate');

  /// Several stand there in the order in which the device wants them.
  String? get audioCodec => _facts['audiocodec']?.split(',').first;

  int? _readNumber(String name) => int.tryParse(_facts[name] ?? '');

  bool get _isDrawnInto => _facts['subtitlemethod'] == SubtitleDeliveryMethod.encode.value;

  /// Whether the server takes over the picture of [file] as it is, where nobody has ruled that out. It makes a new one when
  /// it does not know the bitrate, unless that is a channel, and when there are more bits than it hands out to someone who
  /// is not at home.
  bool isPictureKept(
    MediaSourceInfo file,
    PlaybackCapabilities capabilities, {
    ConversionChoices choices = const ConversionChoices(),
  }) {
    final video = file.videoStream;
    if (video == null) {
      return true;
    }

    final most = videoBitrate;
    final isWithin = switch (video.bitRate) {
      null => file.liveStreamId != null,
      final int rate => most == null || rate <= most,
    };
    return isWithin &&
        !_isDrawnInto &&
        capabilities.segmentVideoCodecs.contains(video.codec?.toLowerCase()) &&
        canPlayPicture(file, capabilities, choices: choices);
  }

  /// How large a new picture of [file] may get, for the server to read in the address. It does not put there what the
  /// profile of a device says about that beside a codec (10.11 and 12.4). Null for as large as the file has it.
  ///
  /// It would also make a new picture where it need not, only to have it this small.
  ScreenSize? findLargest(MediaSourceInfo file, {required ConversionChoices choices}) {
    final (maxWidth, video) = (choices.maxWidth, file.videoStream);
    if (maxWidth == null || video == null) {
      return null;
    }

    final (:width, :height) = fitScreen(maxWidth, video: video);
    return (
      width: min(width, _readNumber('maxwidth') ?? width),
      height: min(height, _readNumber('maxheight') ?? height),
    );
  }
}
