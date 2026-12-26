import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../constants.dart';
import 'webos_facts.dart';

const _files = ['mkv', 'mp4', 'm4v', 'mov', 'ts', 'mpegts', 'm2ts', 'webm', 'avi', 'mpeg', 'mpg', 'vob'];
const _sound = ['aac', 'ac3', 'eac3', 'mp3', 'mp2', 'opus', 'vorbis', 'pcm_s16le', 'pcm_s24le', 'flac'];
const _surroundCodec = 'ac3';
const _hdr = [
  VideoRangeType.sdr,
  VideoRangeType.hdr10,
  // Shown as HDR10. LG has nothing for what makes it more.
  VideoRangeType.hdr10Plus,
  VideoRangeType.hlg,
  VideoRangeType.doviWithHDR10,
  VideoRangeType.doviWithHDR10Plus,
  VideoRangeType.doviWithHLG,
  VideoRangeType.doviWithSDR,
];

/// Nothing may stand beside it. As soon as there is a second one, the server hands out Dolby Vision as it is instead of
/// converting it.
const _sdr = [VideoRangeType.sdr];

/// A file may have a second layer that the TV passes over.
const _hdrInFiles = [VideoRangeType.doviWithEL, VideoRangeType.doviWithELHDR10Plus];
const _dolbyVisionTags = ['dvh1', 'dvhe'];
const _fullHd = (width: 1920, height: 1080);
const _uhd = (width: 3840, height: 2160);
const _uhd8 = (width: 7680, height: 4320);

/// LG TVs with webOS 26. A TV says what its screen can do, but not what it decodes, so that is what LG publishes for each size
/// of screen: https://webostv.developer.lge.com/develop/specifications/video-audio-260
PlaybackCapabilities webosCapabilities(WebosFacts facts) {
  final width = facts.panelWidth ?? _fullHd.width;
  final isFullHd = width <= _fullHd.width;
  // LG has none with 4K that lacks it.
  final hasHdr = facts.hasHdr ?? !isFullHd;
  final hasDolbyVision = hasHdr && (facts.hasDolbyVision ?? false);
  final size = isFullHd ? _fullHd : _uhd;
  // Of the 8K ones, some do not decode VP9 that large.
  final is8k = width >= _uhd8.width;
  final largest = is8k ? _uhd8 : size;
  VideoSupport describe(
    String codec, {
    required ({int width, int height}) size,
    int? level,
    int bits = 10,
    List<RateLimit> rates = const [(above: 0, perSecond: 60)],
  }) => VideoSupport(
    codec: codec,
    maxWidth: size.width,
    maxHeight: size.height,
    maxBitDepth: bits,
    maxLevel: level,
    ranges: hasHdr && bits > 8 ? [..._hdr, if (codec == 'hevc' && hasDolbyVision) VideoRangeType.dovi] : _sdr,
    rangesInFiles: hasHdr && codec == 'hevc' ? _hdrInFiles : const [],
    refusedTags: codec == 'hevc' && !hasDolbyVision ? _dolbyVisionTags : const [],
    profiles: codec == 'hevc' ? const ['Main', 'Main 10'] : const [],
    rates: rates,
  );

  return PlaybackCapabilities(
    containers: _files,
    video: [
      describe(
        'h264',
        size: size,
        level: isFullHd ? 42 : 51,
        bits: 8,
        rates: [(above: 0, perSecond: 60), if (!isFullHd) (above: _fullHd.width, perSecond: 30)],
      ),
      describe(
        'hevc',
        size: largest,
        level: isFullHd
            ? 123
            : is8k
            ? 183
            : 153,
      ),
      describe('av1', size: largest),
      describe('vp9', size: size),
      for (final codec in const ['vp8', 'mpeg2video', 'mpeg1video', 'mpeg4']) describe(codec, size: _fullHd, bits: 8),
    ],
    // TrueHD is in none of LG's lists.
    audioCodecs: [..._sound, if (facts.hasDts ?? false) 'dts'],
    segmentFormat: SegmentFormat.ts,
    segmentVideoCodecs: const ['h264', 'hevc'],
    segmentAudioCodecs: const ['aac', 'ac3', 'eac3', 'mp3'],
    surroundCodec: _surroundCodec,
    opensPieceLists: true,
    speeds: const [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2],
    // Of the others nobody has seen yet what a TV makes of them, so only whoever tries that has them.
    pictureShapes: devBridgeUrl.isEmpty ? const [PictureShape.fit] : PictureShape.values,
    hdr: [
      if (hasHdr) ...[VideoRangeType.hdr10, VideoRangeType.hlg, if (hasDolbyVision) VideoRangeType.dovi],
    ],
    isReported: facts.isReported,
  );
}
