import 'dart:math';

import '../constants.dart';

/// The letters that stand for a codec in MP4 files and in lists of versions, with what servers call it.
const codecsByLetters = {
  'avc1': 'h264',
  'avc3': 'h264',
  'hvc1': 'hevc',
  'hev1': 'hevc',
  'dvh1': 'hevc',
  'dvhe': 'hevc',
  'av01': 'av1',
  'dav1': 'av1',
  'ac-3': 'ac3',
  'ec-3': 'eac3',
  'fLaC': 'flac',
  'alac': 'alac',
  'Opus': 'opus',
};

/// What a server makes of a title: as it says beforehand, or as it came.
class StreamFacts {
  const StreamFacts({this.codec, this.width, this.height, this.bitrate});

  /// The server says in the list of the versions of a title what it would make, the best one first. Asking for that converts
  /// nothing. Null when there is no version.
  static StreamFacts? read(String list) {
    final version = list.split('\n').where((line) => line.startsWith(_versionMark)).firstOrNull;
    if (version == null) {
      return null;
    }

    final size = _size.firstMatch(version);
    int? readNumber(String? text) => int.tryParse(text ?? '');
    return StreamFacts(
      codec: _readCodec(_codecs.firstMatch(version)?[1]),
      width: readNumber(size?[1]),
      height: readNumber(size?[2]),
      bitrate: readNumber(_bitrate.firstMatch(version)?[1]),
    );
  }

  /// What [toJson] made. Null for anything else.
  static StreamFacts? fromJson(Object? json) => json is Map
      ? StreamFacts(
          codec: json['codec'] as String?,
          width: json['width'] as int?,
          height: json['height'] as int?,
          bitrate: json['bitrate'] as int?,
        )
      : null;

  static const _versionMark = '#EXT-X-STREAM-INF:';
  static final _codecs = RegExp('CODECS="([^"]*)"');
  static final _size = RegExp(r'RESOLUTION=(\d+)x(\d+)');
  static final _bitrate = RegExp(r'[:,]BANDWIDTH=(\d+)');

  /// The picture is named first. This is how AAC is written there.
  static String? _readCodec(String? names) {
    final first = names?.split(',').first.split('.').first;
    return first == 'mp4a' ? 'aac' : codecsByLetters[first];
  }

  /// By the name that servers have for it. Of the picture, or of the sound where there is none. Null for one that nobody
  /// here has heard of.
  final String? codec;
  final int? width;
  final int? height;

  /// Of the picture and the sound together.
  final int? bitrate;

  StreamFacts withBitrate(int? bitrate) => StreamFacts(codec: codec, width: width, height: height, bitrate: bitrate);

  /// Whether this has the codec of [other] and about as many lines. What is not known of one is no difference.
  bool isLike(StreamFacts other) {
    final (own, long) = (_longSide, other._longSide);
    return (codec == null || other.codec == null || codec == other.codec) &&
        (own == 0 || long == 0 || min(own, long) >= max(own, long) * sameSizeShare);
  }

  int get _longSide => max(width ?? 0, height ?? 0);

  /// How many lines a screen of 16 to 9 has that the picture fills, such as 1080 for a film of 1920 by 804. Null for what
  /// has no picture.
  int? get lines {
    final lines = max(min(width ?? 0, height ?? 0), (_longSide * 9 / 16).round());
    return lines == 0
        ? null
        : lineSteps.where((step) => min(lines, step) >= max(lines, step) * sameSizeShare).firstOrNull ?? lines;
  }

  Map<String, Object?> toJson() => {'codec': ?codec, 'width': ?width, 'height': ?height, 'bitrate': ?bitrate};

  (String?, int?, int?, int?) get _facts => (codec, width, height, bitrate);

  @override
  bool operator ==(Object other) => other is StreamFacts && other._facts == _facts;

  @override
  int get hashCode => _facts.hashCode;

  @override
  String toString() => '$codec ${width}x$height $bitrate';
}
