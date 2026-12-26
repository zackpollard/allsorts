import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import 'stream_facts.dart';

/// How many bits a second [size] bytes are. Null for what has no length.
int? findRate(int size, Duration length) =>
    length < const Duration(seconds: 1) ? null : size * 8 * Duration.millisecondsPerSecond ~/ length.inMilliseconds;

/// About how many bytes there are of [file] once a server has made something else of it, which nobody knows before. The
/// rates are what it was asked for, and [promised] is what it says that it will make.
int guessSize(
  MediaSourceInfo file, {
  required Duration length,
  required bool isPictureKept,
  required int? pictureRate,
  required int? soundRate,
  StreamFacts? promised,
}) {
  final seconds = length.inSeconds;
  if (seconds == 0) {
    return file.size ?? 0;
  }

  int sizeOf(num? rate) => (rate ?? 0) * seconds ~/ 8;
  final whole = file.size ?? sizeOf(file.bitrate);
  final sound = file.audioStreams.where((track) => !(track.isExternal ?? false));
  final picture = max(0, sound.fold(whole, (rest, track) => rest - sizeOf(track.bitRate)));
  final bits = convertedBitsPerPixel[promised?.codec ?? convertedCodecs.first] ?? 0;
  return switch (file.videoStream) {
    null => sizeOf(soundRate),
    _ when isPictureKept => picture + sizeOf(soundRate),
    MediaStream(:final width, :final height, :final referenceFrameRate) =>
      [
            picture,
            sizeOf(
              (promised?.width ?? width ?? 0) * (promised?.height ?? height ?? 0) * (referenceFrameRate ?? 0) * bits,
            ),
            // Nothing is what comes of a number that the server does not know.
          ].where((size) => size > 0).fold(sizeOf(pictureRate ?? copyBitrate), min) +
          sizeOf(soundRate),
  };
}
