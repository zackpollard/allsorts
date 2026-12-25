import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/channel_logo.dart';
import '../../components/item_card.dart';
import '../../components/observe.dart';
import '../../components/playing_strip.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'cast_texts.dart';
import 'control_screen.dart';
import 'device_panel.dart';
import 'remote_clock.dart';

/// Another device at the lower edge of a page: the one that everything goes to from here, or a TV that this person has on
/// anyway.
class DeviceStrip extends StatelessWidget {
  const DeviceStrip({super.key, required this.remote});

  static const _radius = 5.0;

  final RemotePlayer remote;

  @override
  Widget build(BuildContext context) => Observe(
    SessionScope.of(context).devices.casting,
    builder: (context, _) => RemoteClock(remote: remote, builder: _buildStrip),
  );

  Widget _buildStrip(BuildContext context) {
    final item = remote.item;
    final told = describeCastOf(remote, SessionScope.of(context).devices);
    return PlayingStrip(
      picture: item == null ? const Icon(AppIcons.display, color: Palette.textMuted) : _buildPicture(item),
      title: remote.name,
      text: told ?? (item == null ? t('device_idle') : _describe(item)),
      progress: remote.duration > Duration.zero
          ? StripProgress(TimelineSpan(end: remote.duration).shareOf(remote.position))
          : null,
      onOpen: () => openControls(Navigator.of(context)),
      actions: [
        StripAction(
          label: t('play_on'),
          icon: AppIcons.cast,
          isOn: true,
          onSelect: () => unawaited(openDevices(context)),
        ),
        if (item != null)
          StripAction(
            label: t(remote.isPlaying ? 'pause' : 'play'),
            icon: remote.isPlaying ? AppIcons.pause : AppIcons.play,
            onSelect: () => unawaited(remote.togglePause()),
          ),
      ],
    );
  }

  Widget _buildPicture(BaseItemDto item) => ClipRRect(
    borderRadius: BorderRadius.circular(_radius),
    child: remote.isChannel
        ? ChannelLogo(
            logo: item.poster,
            name: item.channelNumber ?? '',
            size: const Size.square(PlayingStrip.pictureSize),
          )
        : ArtworkImage(
            artwork: item.isHeard ? item.poster : item.wide ?? item.poster,
            width: PlayingStrip.pictureSize,
            icon: item.isHeard ? AppIcons.music : AppIcons.movie,
          ),
  );

  String _describe(BaseItemDto item) {
    final left = remote.duration - remote.position;
    return [captionAnywhere(item).title, if (left > Duration.zero) formatLeft(left)].join(' · ');
  }
}
