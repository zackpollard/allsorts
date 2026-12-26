import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'format.dart';
import 'i18n.dart';

/// `4K`, or `1080p`.
String formatLines(int lines) => lines == lineSteps.first ? '4K' : '${lines}p';

/// `AV1 · 1080p · 3 Mbps`, of what comes or is here. Leaves out what nobody knows.
String describeFacts(StreamFacts facts) => _join(facts.codec, facts.lines, facts.bitrate);

/// The same of what somebody has put together, without what is left as it is.
String describeCustom(CustomQuality custom) => _join(custom.codec, custom.lines, custom.most);

String _join(String? codec, int? lines, int? bitrate) => [
  if (codec != null) formatCodec(codec),
  if (lines != null) formatLines(lines),
  if (bitrate != null) formatBitrate(bitrate),
].join(' · ');

/// Why something else comes of [file] than the [chosen] quality, in a sentence. [facts] are of what does come.
String describeGap(QualityGap gap, {required Quality chosen, required MediaSourceInfo file, StreamFacts? facts}) {
  final StreamFacts(lines: ownLines, bitrate: ownBitrate) = readFacts(file);
  final codec = {'codec': formatCodec(chosen.custom?.codec ?? '')};
  return switch (gap) {
    QualityGap.notAllowed => t('gap_not_allowed'),
    QualityGap.impossible => t('gap_impossible'),
    QualityGap.codecSwitchedOff => t('gap_codec_off', {...codec, 'other': formatCodec(facts?.codec ?? '')}),
    QualityGap.codecNotPlayed => t('gap_codec_unplayed', codec),
    QualityGap.codecNotInChannels => t('gap_codec_channels', codec),
    QualityGap.fewerLines => t('gap_fewer_lines', {
      'rate': formatBitrate(chosen.most ?? 0),
      'lines': formatLines(min(chosen.custom?.lines ?? ownLines ?? 0, ownLines ?? 0)),
      'made': formatLines(facts?.lines ?? 0),
    }),
    QualityGap.fileIsSmaller => t('gap_smaller', {'lines': formatLines(ownLines ?? 0)}),
    QualityGap.fileHasFewerBits => t('gap_fewer_bits', {'rate': formatBitrate(ownBitrate ?? 0)}),
  };
}
