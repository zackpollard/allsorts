import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../input/remote.dart';
import '../screens/screen_corner.dart';
import '../theme.dart';
import 'button_row.dart';
import 'option_menu.dart';
import 'room.dart';
import 'theme_media.dart';
import 'tv_canvas.dart';

/// A long list with what it belongs to beside it. Left and right move between the two.
class SplitPage extends StatelessWidget {
  const SplitPage({
    super.key,
    required this.picture,
    required this.pictureSize,
    required this.title,
    required this.facts,
    required this.actions,
    required this.actionsNode,
    required this.rows,
    required this.rowsNode,
    this.onPlay,
    this.kicker,
    this.theme,
    this.isAutofocused = false,
  });

  static const _sideWidth = 360.0;

  /// The most of a narrow page that this takes.
  static const _sideShare = 0.4;

  /// Of the picture, however low the page is.
  static const _leastShare = 0.5;

  final Widget picture;
  final Size pictureSize;

  /// Above the title, such as the series a season is from.
  final String? kicker;
  final String title;
  final String facts;
  final List<RowAction> actions;
  final FocusNode actionsNode;

  /// For the play key on the actions. The rows have their own. Returns whether it was used.
  final bool Function()? onPlay;
  final Widget rows;
  final FocusNode rowsNode;

  /// Whose song or video goes with the page.
  final BaseItemDto? theme;

  /// Whether the remote starts on the actions.
  final bool isAutofocused;

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left when rowsNode.hasFocus:
        actionsNode.requestFocus();
      case RemoteKey.right when actionsNode.hasFocus && rowsNode.context != null:
        rowsNode.requestFocus();
      case RemoteKey.play || RemoteKey.playPause when actionsNode.hasFocus && !press.isRepeat:
        return onPlay?.call() ?? false;
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: Palette.background),
      if (theme case final BaseItemDto theme) ...[
        ThemeMedia(item: theme),
        // The rows are to be read, whatever moves behind them.
        const ColoredBox(color: Palette.scrim),
      ],
      RemoteArea(
        canFocus: false,
        onPress: _onPress,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: Room.marginsOf(context).start + min(_sideWidth, MediaQuery.sizeOf(context).width * _sideShare),
              padding: EdgeInsetsDirectional.only(
                start: Room.marginsOf(context, inset: 16).start,
                top: Room.of(context).titleTop,
              ),
              child: _side(context),
            ),
            Expanded(
              child: Padding(
                padding: Room.marginsOf(context).copyWith(start: 30),
                child: Column(
                  children: [
                    const CornerSpace.above(),
                    Expanded(child: rows),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _side(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(Sizes.radius),
              child: SizedBox.fromSize(
                size: pictureSize * max(_leastShare, 1 - TvCanvas.missingHeight(context) / 2 / pictureSize.height),
                child: picture,
              ),
            ),
            const SizedBox(height: 16),
            if (kicker case final String kicker)
              Text(kicker, style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(title, style: TextStyles.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (facts.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(facts, style: TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ],
        ),
      ),
      Expanded(
        child: OptionList(
          focusNode: actionsNode,
          isAutofocused: isAutofocused,
          onSelect: (option) => option.value.onSelect(),
          options: [for (final action in actions) Option(value: action, label: action.label, icon: action.icon)],
        ),
      ),
    ],
  );
}
