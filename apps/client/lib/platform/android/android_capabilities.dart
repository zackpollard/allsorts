import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

/// What every Android TV has to play, by the rules Google has for its makers, for as long as this one has not said more.
const publishedCapabilities = PlaybackCapabilities(
  containers: _files,
  video: [VideoSupport(codec: 'h264', maxWidth: 1920, maxHeight: 1080, maxLevel: 42)],
  audioCodecs: ['aac', 'mp3'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac', 'mp3'],
  maxAudioChannels: 2,
  audioContainers: _songs,
  canSeekGrowing: true,
  hasQualities: true,
  speeds: _speeds,
  pictureShapes: PictureShape.values,
);

/// What Media3 reads. It has no use for M2TS, though that is hardly anything but TS.
const _files = [
  'mkv', 'webm', 'mp4', 'm4v', 'mov', '3gp', 'ts', 'mpegts', 'avi', 'mpeg', 'mpg', 'vob', 'flv', //
];
const _songs = ['mp3', 'flac', 'm4a', 'm4b', 'mp4', 'aac', 'ogg', 'oga', 'opus', 'mka', 'webma', 'webm', 'wav', 'ac3'];
const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

/// The server's names for codecs, by Android's.
const _videoNames = {
  'video/avc': 'h264',
  'video/hevc': 'hevc',
  'video/av01': 'av1',
  'video/x-vnd.on2.vp9': 'vp9',
  'video/x-vnd.on2.vp8': 'vp8',
  'video/mpeg2': 'mpeg2video',
  'video/mpeg': 'mpeg1video',
  'video/mp4v-es': 'mpeg4',
  'video/3gpp': 'h263',
  'video/wvc1': 'vc1',
};
const _dolbyVision = 'video/dolby-vision';
const _soundNames = {
  'audio/mp4a-latm': ['aac', 'aac_latm'],
  'audio/ac3': ['ac3'],
  'audio/eac3': ['eac3'],
  'audio/ac4': ['ac4'],
  'audio/vnd.dts': ['dts'],
  'audio/true-hd': ['truehd'],
  'audio/mpeg': ['mp3'],
  'audio/mpeg-L2': ['mp2'],
  'audio/flac': ['flac'],
  'audio/alac': ['alac'],
  'audio/opus': ['opus'],
  'audio/vorbis': ['vorbis'],
};

/// Media3 hands these to the device as they are.
const _plainSound = ['pcm_s16le', 'pcm_s24le', 'pcm_s32le', 'pcm_f32le'];

/// Some TVs say that they decode it, and stay silent. Until someone has heard it, only a receiver gets it.
const _doubtful = {'dts'};

/// The variants of each codec, by the server's names and Android's numbers. Those begin anew with each codec, so the same
/// number means something else for the next.
const _profiles = {
  'h264': {
    0x1: ['Baseline', 'Constrained Baseline'],
    0x10000: ['Constrained Baseline'],
    0x2: ['Main'],
    0x8: ['High', 'Main', 'Constrained Baseline'],
    0x80000: ['Constrained High'],
    0x10: ['High 10'],
  },
  'hevc': {
    0x1: ['Main'],
    0x2: ['Main 10', 'Main'],
    0x1000: ['Main 10'],
    0x2000: ['Main 10'],
  },
  'vp9': {
    0x1: ['Profile 0'],
    0x4: ['Profile 2'],
    0x1000: ['Profile 2'],
    0x4000: ['Profile 2'],
  },
  'mpeg4': {
    0x1: ['Simple Profile'],
    0x8000: ['Advanced Simple Profile'],
  },
};

/// Which of them have 10 bits.
const _deepProfiles = {
  'h264': {0x10},
  'hevc': {0x2, 0x1000, 0x2000},
  'vp9': {0x4, 0x1000, 0x4000},
  'av1': {0x2, 0x1000, 0x2000},
};

/// The levels of each codec as files and servers write them. Android gives every one of them a bit of its own.
const _levels = {
  'h264': [10, 9, 11, 12, 13, 20, 21, 22, 30, 31, 32, 40, 41, 42, 50, 51, 52, 60, 61, 62],
  'hevc': [30, 60, 63, 90, 93, 120, 123, 150, 153, 156, 180, 183, 186],
};

/// Android cannot be asked whether a decoder makes whole pictures of those that come in halves. Chips in TVs are taken to do
/// it, because broadcasts need it. Of the programs that Google wrote, only the one for this does.
const _wholeFromHalves = {'mpeg2video'};

/// What carries a picture for screens of each kind, whatever else is in there. A second layer of Dolby Vision is not among it:
/// Media3 finds no decoder for a video with two, and plays the sound of it only.
const _hdr10 = [VideoRangeType.hdr10, VideoRangeType.hdr10Plus];
const _hlg = [VideoRangeType.hlg];

/// The same with Dolby Vision, for as long as the file is left as it is. Media3 only goes by the list of a repackaged one to
/// know that it is in there, and nobody has seen that work yet. So the server takes it out.
const _dolbyVisionOnHdr10 = [VideoRangeType.doviWithHDR10, VideoRangeType.doviWithHDR10Plus];
const _dolbyVisionOnHlg = [VideoRangeType.doviWithHLG];

/// The number that Android has for the Dolby Vision that carries no other picture.
const _dolbyVisionAlone = 0x20;

/// A film has no fewer pictures a second.
const _slowest = 24;
const _surroundCodec = 'ac3';
const _mostChannels = 8;

/// What this device plays as things are now. `Abilities.kt` says so again when a receiver or another screen comes or goes.
class AndroidAbilities {
  AndroidAbilities._(this._logger);

  static const _channel = MethodChannel('client/abilities');

  static Future<AndroidAbilities> ask(Logger logger) async {
    final abilities = AndroidAbilities._(logger);
    _channel.setMethodCallHandler((call) async => abilities._read(call.arguments));
    try {
      abilities._read(await _channel.invokeMethod<Object?>('describe'));
    } on PlatformException catch (error, stack) {
      logger.error('Android did not say what this device decodes', error, stack);
    }
    return abilities;
  }

  final Logger _logger;

  PlaybackCapabilities get capabilities => _capabilities;
  PlaybackCapabilities _capabilities = publishedCapabilities;

  void _read(Object? facts) {
    _capabilities = readCapabilities(facts! as Map<Object?, Object?>);
    _logger.debug('This device plays ${_capabilities.video.map((video) => video.codec).join(', ')}');
  }
}

/// Makes sense of what `Abilities.kt` has found out. A decoder and a screen can each do less than the other, and only what
/// both can do counts.
PlaybackCapabilities readCapabilities(Map<Object?, Object?> facts) {
  final decoders = [
    for (final decoder in facts['video']! as List<Object?>) _Decoder(decoder! as Map<Object?, Object?>),
  ];
  final screen = {...(facts['hdr']! as List<Object?>).cast<VideoRangeType>()};
  final passed = {
    for (final MapEntry(key: type, value: channels) in (facts['passedOn']! as Map<Object?, Object?>).entries)
      for (final codec in _soundNames[type] ?? const <String>[]) codec: channels! as int,
  };
  // Without a cable the sound goes no further than the loudspeakers of this device, whoever decodes it in there.
  final hasReceiver = facts['hasCable']! as bool;
  final decoded = {
    for (final type in facts['sound']! as List<Object?>) ...?_soundNames[type],
    if (!hasReceiver) ...passed.keys,
    ..._plainSound,
  }.difference(_doubtful);
  final passedOn = hasReceiver ? passed : const <String, int>{};
  final isDolbyVisionShown =
      screen.contains(VideoRangeType.dovi) &&
      decoders.any((decoder) => decoder.type == _dolbyVision && decoder.profiles.contains(_dolbyVisionAlone));
  final video = [
    for (final MapEntry(key: type, value: codec) in _videoNames.entries)
      ?_describeVideo(
        codec,
        decoders.where((decoder) => decoder.type == type),
        screen: screen,
        isDolbyVisionShown: isDolbyVisionShown,
      ),
  ];
  final hasDepth = video.any((support) => support.maxBitDepth > 8);
  final sound = {...decoded, ...passedOn.keys};
  return PlaybackCapabilities(
    containers: _files,
    video: video,
    audioCodecs: [...decoded],
    passedOn: passedOn,
    segmentFormat: SegmentFormat.ts,
    segmentVideoCodecs: [
      ...const ['h264', 'hevc'].where((codec) => video.any((support) => support.codec == codec)),
    ],
    fmp4VideoCodecs: [if (video.any((support) => support.codec == 'av1')) 'av1'],
    segmentAudioCodecs: [
      ...const ['aac', 'ac3', 'eac3', 'mp3'].where(sound.contains),
    ],
    surroundCodec: sound.contains(_surroundCodec) ? _surroundCodec : null,
    maxAudioChannels: _mostChannels,
    audioContainers: _songs,
    canSeekGrowing: true,
    hasQualities: true,
    speeds: _speeds,
    pictureShapes: PictureShape.values,
    hdr: [if (hasDepth) ...screen],
    hasScreenRates: facts['hasScreenRates']! as bool,
    isReported: true,
  );
}

/// Null when none of the [decoders] is fast enough for any size.
VideoSupport? _describeVideo(
  String codec,
  Iterable<_Decoder> decoders, {
  required Set<VideoRangeType> screen,
  required bool isDolbyVisionShown,
}) {
  final able = [...decoders.where((decoder) => decoder.sizes.isNotEmpty)];
  if (able.isEmpty) {
    return null;
  }

  final best = able.reduce((a, b) => b.sizes.first.width > a.sizes.first.width ? b : a);
  final isDeep = best.profiles.any({...?_deepProfiles[codec]}.contains);
  final rates = <RateLimit>[];
  var above = 0;
  for (final size in best.sizes.reversed) {
    if (rates.lastOrNull?.perSecond != size.rate) {
      rates.add((above: above, perSecond: size.rate));
    }
    above = size.width;
  }
  return VideoSupport(
    codec: codec,
    maxWidth: best.sizes.first.width,
    maxHeight: best.sizes.first.height,
    isUprightShown: best.isUprightShown,
    maxBitDepth: isDeep ? 10 : 8,
    maxLevel: _readLevel(codec, best.highestLevel),
    ranges: [
      VideoRangeType.sdr,
      // Nothing may stand beside it where there is no HDR. As soon as there is a second one, the server hands out Dolby
      // Vision as it is instead of converting it.
      if (isDeep) ...[
        if (screen.contains(VideoRangeType.hdr10)) ..._hdr10,
        if (screen.contains(VideoRangeType.hlg)) ..._hlg,
      ],
    ],
    rangesInFiles: [
      if (isDeep) ...[
        if (screen.contains(VideoRangeType.hdr10)) ..._dolbyVisionOnHdr10,
        if (screen.contains(VideoRangeType.hlg)) ..._dolbyVisionOnHlg,
        if (screen.isNotEmpty) VideoRangeType.doviWithSDR,
        if (codec == 'hevc' && isDolbyVisionShown) VideoRangeType.dovi,
      ],
    ],
    profiles: {for (final number in best.profiles) ...?_profiles[codec]?[number]}.toList(),
    rates: rates,
    isInterlacedShown: best.isChip || _wholeFromHalves.contains(codec),
  );
}

/// The highest bit is the highest level. HEVC has two for each, one of them for films that come in faster.
int? _readLevel(String codec, int android) {
  final bit = android.bitLength - 1;
  return bit < 0 ? null : _levels[codec]?.elementAtOrNull(codec == 'hevc' ? bit ~/ 2 : bit);
}

/// One of the decoders of this device, for one codec.
class _Decoder {
  _Decoder(Map<Object?, Object?> facts)
    : type = facts['type']! as String,
      isChip = facts['isChip']! as bool,
      isUprightShown = facts['isUprightShown']! as bool,
      profiles = {for (final entry in facts['profiles']! as List<Object?>) (entry! as List<Object?>).first! as int},
      highestLevel = (facts['profiles']! as List<Object?>).fold(
        0,
        (highest, entry) => max(highest, (entry! as List<Object?>).last! as int),
      ),
      sizes = [
        for (final size in facts['sizes']! as List<Object?>)
          if (size case [final int width, final int height, final int rate] when rate >= _slowest)
            (width: width, height: height, rate: rate),
      ];

  final String type;
  final bool isChip;
  final bool isUprightShown;
  final Set<int> profiles;
  final int highestLevel;

  /// How many pictures a second of each size, the largest first.
  final List<({int width, int height, int rate})> sizes;
}
