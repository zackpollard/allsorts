import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

/// What AVPlayer plays on the oldest devices with iOS 15, for as long as this one has not said more.
const publishedCapabilities = PlaybackCapabilities(
  containers: _files,
  video: [_plainH264],
  audioCodecs: ['aac', 'mp3', ..._plainSound],
  segmentFormat: SegmentFormat.fmp4,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac'],
  audioContainers: _songs,
  canSeekGrowing: true,
  opensPieceLists: true,
  isGapless: true,
  speeds: _speeds,
  pictureShapes: PictureShape.values,
);

const _plainH264 = VideoSupport(
  codec: 'h264',
  maxWidth: 1920,
  maxHeight: 1080,
  isUprightShown: true,
  maxLevel: 42,
  profiles: _h264Profiles,
  isInterlacedShown: false,
);

const _files = ['mp4', 'm4v', 'mov'];
const _songs = ['mp3', 'flac', 'm4a', 'm4b', 'mp4', 'aac', 'wav', 'aiff', 'aif', 'ogg', 'oga', 'opus', 'ac3', 'eac3'];
const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
const _plainSound = [
  'pcm_s16le', 'pcm_s24le', 'pcm_s32le', 'pcm_f32le', 'pcm_s16be', 'pcm_s24be', //
];

/// AVPlayer says that it plays the others, with more bits or finer colours, and then shows nothing.
const _h264Profiles = ['Constrained Baseline', 'Baseline', 'Main', 'Constrained High', 'High'];
const _hevcProfiles = ['Main', 'Main 10'];

/// The server's names for codecs, with one that stands for each when AVPlayer is asked.
const _videoTypes = {
  'h264': 'video/mp4; codecs="avc1.640033"',
  'hevc': 'video/mp4; codecs="hvc1.2.4.L153.B0"',
  'av1': 'video/mp4; codecs="av01.0.12M.10"',
};
const _soundTypes = {
  'aac': 'audio/mp4; codecs="mp4a.40.2"',
  'ac3': 'audio/mp4; codecs="ac-3"',
  'eac3': 'audio/mp4; codecs="ec-3"',
  'alac': 'audio/mp4; codecs="alac"',
  'flac': 'audio/mp4; codecs="fLaC"',
  'opus': 'audio/mp4; codecs="Opus"',
  'mp3': 'audio/mpeg',
};

/// HDR in every wrapping that carries a picture for ordinary HDR as well. Dolby Vision with a second layer is not among
/// it, so the server takes that out. AVPlayer makes ordinary colours of all of it where the screen has no HDR.
const _hdr = [
  VideoRangeType.hdr10,
  VideoRangeType.hdr10Plus,
  VideoRangeType.hlg,
  VideoRangeType.doviWithHDR10,
  VideoRangeType.doviWithHDR10Plus,
  VideoRangeType.doviWithHLG,
  VideoRangeType.doviWithSDR,
];

/// What this device plays as things are now. `Abilities.swift` says so again when another screen comes or goes.
class AppleAbilities {
  AppleAbilities._(this._logger);

  static const channel = MethodChannel('client/abilities');

  static Future<AppleAbilities> ask(Logger logger) async {
    final abilities = AppleAbilities._(logger);
    channel.setMethodCallHandler((call) async => abilities._ask());
    await abilities._ask();
    return abilities;
  }

  final Logger _logger;

  PlaybackCapabilities get capabilities => _capabilities;
  PlaybackCapabilities _capabilities = publishedCapabilities;

  Future<void> _ask() async {
    try {
      final facts = await channel.invokeMapMethod<String, List<Object?>>('describe', [
        ..._videoTypes.values,
        ..._soundTypes.values,
      ]);
      _capabilities = readCapabilities(facts!);
      _logger.debug('This device plays ${_capabilities.video.map((video) => video.codec).join(', ')}');
    } on PlatformException catch (error, stack) {
      _logger.error('iOS did not say what this device plays', error, stack);
    }
  }
}

/// Makes sense of what `Abilities.swift` has found out. AVPlayer names more than it has a chip for, and what a chip does not
/// decode is too slow for a film, or stays dark.
PlaybackCapabilities readCapabilities(Map<String, List<Object?>> facts) {
  final (plays, chips) = ({...facts['plays']!}, {...facts['chips']!});
  final screen = [...facts['hdr']!.cast<VideoRangeType>()];
  final sound = [
    for (final MapEntry(key: codec, value: type) in _soundTypes.entries)
      if (plays.contains(type)) codec,
  ];
  bool has(String codec) => plays.contains(_videoTypes[codec]) && chips.contains(codec);
  final deep = [
    if (has('hevc')) 'hevc',
    if (has('av1')) 'av1', //
  ];
  return PlaybackCapabilities(
    containers: _files,
    video: [
      // The chips that decode HEVC also have the size for films in 4K.
      if (has('hevc'))
        const VideoSupport(
          codec: 'h264',
          maxWidth: _widest,
          maxHeight: _highest,
          isUprightShown: true,
          maxLevel: 52,
          profiles: _h264Profiles,
          isInterlacedShown: false,
        )
      else
        _plainH264,
      for (final codec in deep)
        VideoSupport(
          codec: codec,
          maxWidth: _widest,
          maxHeight: _highest,
          isUprightShown: true,
          maxBitDepth: 10,
          ranges: [
            VideoRangeType.sdr,
            ..._hdr,
            // Its colours are of a kind of their own, so that this is for screens that know them.
            if (screen.contains(VideoRangeType.dovi)) VideoRangeType.dovi,
          ],
          refusedTags: codec == 'hevc' ? const ['hev1', 'dvhe'] : const [],
          profiles: codec == 'hevc' ? _hevcProfiles : const [],
          isInterlacedShown: false,
        ),
    ],
    audioCodecs: [...sound, ..._plainSound],
    segmentFormat: SegmentFormat.fmp4,
    segmentVideoCodecs: ['h264', ...deep],
    // Repackaged, AVPlayer does not know MP3.
    segmentAudioCodecs: [...sound.where((codec) => codec != 'mp3')],
    maxAudioChannels: _mostChannels,
    audioContainers: _songs,
    canSeekGrowing: true,
    opensPieceLists: true,
    isGapless: true,
    speeds: _speeds,
    pictureShapes: PictureShape.values,
    hdr: screen,
    isReported: true,
  );
}

/// As cinemas have them.
const _widest = 4096;
const _highest = 2304;
const _mostChannels = 8;
