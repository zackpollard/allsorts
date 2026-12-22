import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'tv_facts.dart';

const _hdr = [
  VideoRangeType.sdr,
  VideoRangeType.hdr10,
  VideoRangeType.hdr10Plus,
  VideoRangeType.hlg,
  // Samsung has no Dolby Vision, but these carry a picture it does understand. `dovi` alone has none, and
  // the TV would show it in wrong colours without complaining.
  VideoRangeType.doviWithHDR10,
  VideoRangeType.doviWithHDR10Plus,
  VideoRangeType.doviWithHLG,
  VideoRangeType.doviWithSDR,
];

/// Nothing may stand beside it. As soon as there is a second one, the server hands out Dolby Vision as it is
/// instead of converting it.
const _sdr = [VideoRangeType.sdr];

/// Here the TV passes over what it does not understand.
const _hdrInFiles = [VideoRangeType.doviWithEL, VideoRangeType.doviWithELHDR10Plus, VideoRangeType.doviInvalid];
const _doviTags = ['dvh1', 'dvhe'];

/// The TV's names for codecs. Any other spelling gets a no.
const _videoNames = {
  'h264': 'H264',
  'hevc': 'HEVC',
  'av1': 'AV1',
  'vp9': 'VP9',
  'vp8': 'VP8',
  'mpeg2video': 'MPEG2',
  'mpeg1video': 'MPEG1',
  'mpeg4': 'MPEG4',
  'vc1': 'WMV',
};
const _soundNames = {
  'aac': 'AAC',
  'ac3': 'AC3',
  'eac3': 'E-AC3',
  'ac4': 'AC4',
  'mp3': 'MPEG',
  'mp2': 'MPEG',
  'opus': 'OPUS',
  'vorbis': 'Vorbis',
  'pcm_s16le': 'PCM',
  'pcm_s24le': 'PCM',
  'dts': 'DTS',
};

/// Decoded by the player itself, so the chip knows nothing of it. The other way round, the chip knows TrueHD,
/// but the player refuses it.
const _softwareSound = ['flac'];

/// What Samsung publishes for every TV since 2021, for TVs that do not answer.
const _publishedSound = ['aac', 'ac3', 'eac3', 'mp3', 'mp2', 'opus', 'vorbis', 'pcm_s16le', 'pcm_s24le'];

/// The largest first. Cinema is a little wider than 4K, and not every TV decodes it.
const _sizes = [(width: 7680, height: 4320), (width: 4096, height: 2160), _uhd, _fullHd];
const _uhd = (width: 3840, height: 2160);
const _fullHd = (width: 1920, height: 1080);
const _depths = [10, 8];
const _rates = [120, 60, _slowest];
const _slowest = 30;

final videoQuestions = <VideoQuestion>[
  for (final codec in _videoNames.values)
    for (final size in _sizes)
      for (final bits in _depths)
        for (final perSecond in _rates)
          (codec: codec, bits: bits, width: size.width, height: size.height, perSecond: perSecond),
];
final soundQuestions = {..._soundNames.values}.toList();

/// Samsung TVs from 2021. What they decode, they say themselves. The rest was measured on The Frame 2021, see
/// docs/design.md: the public player accepts HLS only as MPEG-TS, and goes silent above twice the speed.
PlaybackCapabilities tizenCapabilities(TvFacts facts) {
  final decoders = facts.decoders;
  final sound = [
    if (decoders == null)
      ..._publishedSound
    else
      for (final MapEntry(key: codec, value: name) in _soundNames.entries)
        if (decoders.sound.contains(name)) codec,
    ..._softwareSound,
  ];
  final hasHdr = !facts.isWithoutHdr;
  final video = decoders == null
      ? _publishedVideo(isFullHd: (facts.panelWidth ?? _uhd.width) <= _fullHd.width, hasHdr: hasHdr)
      : [for (final codec in _videoNames.keys) ?_decodedVideo(codec, decoders.video, hasHdr: hasHdr)];
  final videoCodecs = {for (final support in video) support.codec};
  return PlaybackCapabilities(
    containers: const ['mkv', 'mp4', 'm4v', 'mov', 'ts', 'mpegts', 'm2ts', 'webm', 'avi'],
    video: video,
    audioCodecs: sound,
    segmentFormat: SegmentFormat.ts,
    segmentVideoCodecs: [
      ...const ['h264', 'hevc'].where(videoCodecs.contains),
    ],
    segmentAudioCodecs: [
      ...const ['aac', 'ac3', 'eac3', 'mp3'].where(sound.contains),
    ],
    speeds: const [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2],
    pictureShapes: PictureShape.values,
    maxStreams: _isBefore(facts.platformVersion, _firstWithoutStreamLimit) ? _streamLimit : null,
    canSeekGrowing: true,
    isReported: decoders != null,
  );
}

/// Null when the TV decodes none of it.
VideoSupport? _decodedVideo(String codec, Set<VideoQuestion> accepted, {required bool hasHdr}) {
  bool can(({int width, int height}) size, int bits, int perSecond) => accepted.contains((
    codec: _videoNames[codec]!,
    bits: bits,
    width: size.width,
    height: size.height,
    perSecond: perSecond,
  ));

  final size = _sizes.where((size) => can(size, _depths.last, _slowest)).firstOrNull;
  if (size == null) {
    return null;
  }

  final bits = _depths.firstWhere((bits) => can(size, bits, _slowest));
  int fastest(({int width, int height}) size) =>
      _rates.firstWhere((rate) => can(size, bits, rate), orElse: () => _slowest);
  return _videoSupport(
    codec,
    size: size,
    bits: bits,
    hasHdr: hasHdr,
    rates: [
      (above: 0, perSecond: fastest(_fullHd)),
      if (size.width > _fullHd.width) (above: _fullHd.width, perSecond: fastest(size)),
    ],
  );
}

List<VideoSupport> _publishedVideo({required bool isFullHd, required bool hasHdr}) => [
  for (final (codec, bits) in const [('h264', 8), ('hevc', 10), ('av1', 10), ('vp9', 10)])
    _videoSupport(codec, size: isFullHd ? _fullHd : _uhd, bits: bits, hasHdr: hasHdr),
  for (final codec in const ['mpeg2video', 'mpeg4', 'vc1'])
    _videoSupport(codec, size: _fullHd, bits: 8, hasHdr: hasHdr),
];

VideoSupport _videoSupport(
  String codec, {
  required ({int width, int height}) size,
  required int bits,
  required bool hasHdr,
  List<RateLimit> rates = const [],
}) {
  final isHdr = hasHdr && bits > 8;
  return VideoSupport(
    codec: codec,
    maxWidth: size.width,
    maxHeight: size.height,
    maxBitDepth: bits,
    maxLevel: _levelOf(codec, isFullHd: size.width <= _fullHd.width),
    ranges: isHdr ? _hdr : _sdr,
    rangesInFiles: isHdr && codec == 'hevc' ? _hdrInFiles : const [],
    refusedTags: codec == 'hevc' ? _doviTags : const [],
    rates: rates,
  );
}

/// The highest level of its standard that a TV of this size has to decode. HEVC files often claim more than
/// they need, so where the size is no concern, all of its levels are fine.
int? _levelOf(String codec, {required bool isFullHd}) => switch (codec) {
  'h264' => isFullHd ? 42 : 51,
  'hevc' => isFullHd ? 123 : 183,
  _ => null,
};

/// Older TVs refuse files with more tracks than this, as the official app found out.
const _streamLimit = 32;
const _firstWithoutStreamLimit = (major: 6, minor: 5);

/// A version that cannot be read counts as an old one.
bool _isBefore(String version, ({int major, int minor}) other) {
  final numbers = [for (final part in version.split('.')) int.tryParse(part) ?? 0, 0, 0];
  return numbers[0] < other.major || (numbers[0] == other.major && numbers[1] < other.minor);
}
