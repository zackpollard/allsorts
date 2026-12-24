import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/reading_page.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';

/// What is in the files of an item, for when it matters which codec or bitrate they have.
void openMediaInfo(BuildContext context, BaseItemDto item) {
  final isAdmin = SessionScope.of(context).profile.isAdministrator;
  openReadingPage(
    context,
    title: item.name ?? t('media_info'),
    children: [
      for (final source in item.mediaSources) ...[
        FactList(
          title: source.name,
          facts: _describeFile(source, hasPath: isAdmin),
        ),
        for (final stream in source.mediaStreams)
          if (_describeKind(stream) case final String kind) FactList(title: kind, facts: _describeStream(stream)),
      ],
    ],
  );
}

List<Fact> _facts(Map<String, String?> facts) => [
  for (final MapEntry(:key, :value) in facts.entries)
    if (value != null && value.isNotEmpty) (label: key, value: value),
];

List<Fact> _describeFile(MediaSourceInfo source, {required bool hasPath}) => _facts({
  t('info_container'): source.container,
  t('info_size'): switch (source.size) {
    final int size => formatSize(size),
    _ => null,
  },
  t('info_length'): switch (source.runTimeTicks) {
    final int ticks => formatClock(ticks.ticks),
    _ => null,
  },
  t('info_bitrate'): _describeBitrate(source.bitrate),
  if (hasPath) t('info_path'): source.path,
});

String? _describeKind(MediaStream stream) => switch (stream.type) {
  MediaStreamType.video => t('video'),
  MediaStreamType.audio => t('audio'),
  MediaStreamType.subtitle => t('subtitles'),
  MediaStreamType.lyric => t('lyrics'),
  _ => null,
};

List<Fact> _describeStream(MediaStream stream) => _facts({
  t('info_title'): stream.displayTitle ?? stream.title,
  t('info_language'): stream.language,
  t('info_codec'): [if (stream.codec case final String codec) formatCodec(codec), ?stream.profile].join(' · '),
  if (stream.type == MediaStreamType.video) ..._describePicture(stream),
  if (stream.type == MediaStreamType.audio) ..._describeSound(stream),
  t('info_bitrate'): _describeBitrate(stream.bitRate),
  t('info_flags'): [
    if (stream.isDefault ?? false) t('info_default'),
    if (stream.isForced ?? false) t('info_forced'),
    if (stream.isExternal ?? false) t('info_external'),
    if (stream.isHearingImpaired ?? false) t('info_hearing_impaired'),
  ].join(', '),
});

Map<String, String?> _describePicture(MediaStream stream) => {
  t('info_level'): switch (stream.level) {
    final double level when level > 0 => '${level.round()}',
    _ => null,
  },
  t('info_resolution'): stream.width == null || stream.height == null ? null : '${stream.width} × ${stream.height}',
  t('info_aspect_ratio'): [?stream.aspectRatio, if (stream.isAnamorphic ?? false) t('info_anamorphic')].join(' · '),
  t('info_frame_rate'): switch (stream.averageFrameRate ?? stream.realFrameRate) {
    final double rate => _shorten(rate),
    _ => null,
  },
  t('info_interlaced'): (stream.isInterlaced ?? false) ? t('yes') : null,
  t('info_range'): stream.videoDoViTitle ?? formatRange(stream.videoRangeType) ?? stream.videoRange?.value,
  t('info_colours'): {?stream.colorSpace, ?stream.colorTransfer, ?stream.colorPrimaries}.join(', '),
  t('info_bit_depth'): _describeBits(stream.bitDepth),
  t('info_pixel_format'): stream.pixelFormat,
};

Map<String, String?> _describeSound(MediaStream stream) => {
  t('info_channels'): stream.channelLayout ?? stream.channels?.toString(),
  t('info_sample_rate'): switch (stream.sampleRate) {
    final int rate => '${_shorten(rate / 1000)} kHz',
    _ => null,
  },
  t('info_bit_depth'): _describeBits(stream.bitDepth),
};

String? _describeBits(int? depth) => depth == null || depth == 0 ? null : t('info_bits', {'count': depth});

String? _describeBitrate(int? rate) => rate == null || rate == 0 ? null : formatBitrate(rate);

/// `23.976`, `25`.
String _shorten(double value) => value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
