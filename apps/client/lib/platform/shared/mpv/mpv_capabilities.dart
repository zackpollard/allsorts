import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'mpv.dart';

/// Dolby Vision alone is not among them: this way of drawing with mpv shows it in wrong colours, so the server converts
/// it. The others carry a picture that mpv understands.
const _ranges = [
  VideoRangeType.sdr,
  VideoRangeType.hdr10,
  VideoRangeType.hdr10Plus,
  VideoRangeType.hlg,
  VideoRangeType.doviWithHDR10,
  VideoRangeType.doviWithHDR10Plus,
  VideoRangeType.doviWithHLG,
  VideoRangeType.doviWithSDR,
];

/// What is passed over in a file.
const _rangesInFiles = [VideoRangeType.doviWithEL, VideoRangeType.doviWithELHDR10Plus, VideoRangeType.doviInvalid];

/// The codecs that servers have files in, by names that Jellyfin and FFmpeg share, with the most bits of each.
const _video = {
  'h264': 10,
  'hevc': 12,
  'av1': 12,
  'vp9': 12,
  'vp8': 8,
  'mpeg2video': 8,
  'mpeg1video': 8,
  'mpeg4': 8,
  'msmpeg4v2': 8,
  'msmpeg4v3': 8,
  'vc1': 8,
  'wmv3': 8,
  'wmv2': 8,
  'wmv1': 8,
  'h263': 8,
  'flv1': 8,
  'vp6f': 8,
  'theora': 8,
  'mjpeg': 8,
  'dvvideo': 8,
  'prores': 12,
  'rv40': 8,
  'rv30': 8,
};
const _sound = [
  'aac',
  'aac_latm',
  'ac3',
  'eac3',
  'dts',
  'truehd',
  'mlp',
  'flac',
  'alac',
  'opus',
  'vorbis',
  'mp3',
  'mp2',
  'mp1', //
  'wmav1', 'wmav2', 'wmapro', 'wmalossless', 'ape', 'wavpack', 'tta', 'cook', //
  'pcm_s16le', 'pcm_s24le', 'pcm_s32le', 'pcm_s16be', 'pcm_s24be', 'pcm_f32le', 'pcm_u8', 'pcm_bluray', 'pcm_dvd', //
  'pcm_alaw', 'pcm_mulaw',
];

/// The server's names for kinds of file, by FFmpeg's.
const _files = {
  'matroska': ['mkv', 'webm'],
  'mov': ['mp4', 'm4v', 'mov', '3gp'],
  'mpegts': ['ts', 'mpegts', 'm2ts'],
  'avi': ['avi'],
  'mpeg': ['mpeg', 'mpg', 'vob'],
  'flv': ['flv'],
  'asf': ['asf', 'wmv'],
  'ogg': ['ogv', 'ogg'],
  'wtv': ['wtv'],
  'rm': ['rm', 'rmvb'],
};
const _soundFiles = {
  'mp3': ['mp3'],
  'flac': ['flac'],
  'mov': ['m4a', 'm4b', 'mp4'],
  'aac': ['aac'],
  'ogg': ['ogg', 'oga', 'opus'],
  'matroska': ['mka', 'webma', 'webm'],
  'asf': ['wma', 'asf'],
  'wav': ['wav'],
  'aiff': ['aiff', 'aif'],
  'ape': ['ape'],
  'wv': ['wv'],
  'tta': ['tta'],
  'ac3': ['ac3'],
  'dts': ['dts'],
};

/// What is sent to it in pieces, preferred first.
const _segmentVideo = ['h264', 'hevc'];
const _segmentSound = ['aac', 'ac3', 'eac3', 'mp3'];

/// Of the mpv that comes with the app, without asking it: it was built with all that is in these lists.
final ownAbilities = (codecs: {..._video.keys, ..._sound}, files: {..._files.keys, ..._soundFiles.keys});

/// Everything this build of mpv decodes. How large and how fast a video may be is up to the computer, which nobody can
/// ask. mpv leaves out pictures where it is too slow. [hdr] is what the screen shows.
PlaybackCapabilities mpvCapabilities(MpvAbilities abilities, {List<VideoRangeType> hdr = const []}) {
  List<String> known(Iterable<String> codecs) => [...codecs.where(abilities.codecs.contains)];
  List<String> readable(Map<String, List<String>> files) => [
    for (final MapEntry(:key, :value) in files.entries)
      if (abilities.files.contains(key)) ...value,
  ];
  return PlaybackCapabilities(
    containers: readable(_files),
    video: [
      for (final codec in known(_video.keys))
        VideoSupport(
          codec: codec,
          maxWidth: 8192,
          maxHeight: 4320,
          maxBitDepth: _video[codec]!,
          ranges: _ranges,
          rangesInFiles: _rangesInFiles,
        ),
    ],
    audioCodecs: known(_sound),
    segmentFormat: SegmentFormat.ts,
    segmentVideoCodecs: known(_segmentVideo),
    fmp4VideoCodecs: known(const ['av1']),
    segmentAudioCodecs: known(_segmentSound),
    maxAudioChannels: 8,
    hdr: hdr,
    audioContainers: readable(_soundFiles),
    canSeekGrowing: true,
    // It forgets what it has read ahead, and reads the video again from there.
    stopsForSubtitles: true,
    speeds: const [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2],
    pictureShapes: PictureShape.values,
  );
}
