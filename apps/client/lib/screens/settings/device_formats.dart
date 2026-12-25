import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/reading_page.dart';
import '../../components/room.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../../theme.dart';

/// What this device plays without help from the server, for people who wonder why something is converted.
void openDeviceFormats(BuildContext context) {
  final capabilities = ServicesScope.of(context).platform.capabilities;
  openReadingPage(
    context,
    title: t('device_formats'),
    children: [
      Text(t(capabilities.isReported ? 'device_formats_reported' : 'device_formats_published', {'app': appName})),
      Text(t('video'), style: TextStyles.heading),
      for (final video in capabilities.video) _Format(video),
      Text(t('audio'), style: TextStyles.heading),
      Text(
        capabilities.soundCodecs.map(formatCodec).join('  ·  '),
        style: TextStyles.body.copyWith(color: Palette.textMuted),
      ),
    ],
  );
}

class _Format extends StatelessWidget {
  const _Format(this.video);

  final VideoSupport video;

  @override
  Widget build(BuildContext context) {
    final name = Text(formatCodec(video.codec));
    final words = Text(describeVideoSupport(video), style: TextStyles.body.copyWith(color: Palette.textMuted));
    return Room.of(context).isNarrow
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, words])
        : Row(
            children: [
              SizedBox(width: 200, child: name),
              Expanded(child: words),
            ],
          );
  }
}

String describeVideoSupport(VideoSupport video) => [
  t('up_to', {'size': '${video.maxWidth} × ${video.maxHeight}'}),
  if (video.rates.lastOrNull case final RateLimit rate) '${rate.perSecond} fps',
  t('info_bits', {'count': video.maxBitDepth}),
  if (video.ranges.length > 1) 'HDR',
].join('  ·  ');
