import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/channel_logo.dart';
import '../../components/room_text.dart';
import '../../theme.dart';

/// A channel where there is little room from side to side: its number and logo, and beside them the [lines] about it.
class ChannelLine extends StatelessWidget {
  const ChannelLine({super.key, required this.channel, required this.isMarked, this.spacing = 0, required this.lines});

  static const _numberWidth = 40.0;
  static const _logo = Size(52, 36);

  /// In less there is no room for the logo too.
  static const _widthForLogo = 250.0;

  final BaseItemDto channel;

  /// Whether it is the one that counts, such as the one someone watches.
  final bool isMarked;
  final double spacing;
  final List<Widget> lines;

  @override
  Widget build(BuildContext context) {
    final growth = RoomText.growthOf(context);
    return LayoutBuilder(
      builder: (_, room) => Row(
        spacing: 12,
        children: [
          SizedBox(
            width: _numberWidth * growth,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                channel.channelNumber ?? '',
                style: TextStyles.label.copyWith(color: isMarked ? Palette.accent : Palette.textMuted),
              ),
            ),
          ),
          if (room.maxWidth >= _widthForLogo * growth) ChannelLogo(logo: channel.channelLogo, name: '', size: _logo),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: spacing,
              children: lines,
            ),
          ),
        ],
      ),
    );
  }
}
