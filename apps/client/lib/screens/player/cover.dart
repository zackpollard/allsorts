import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/facts_line.dart';
import '../../components/room.dart';
import '../../components/sheet.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';

/// Something that needs an answer before the video can go on, so it takes the remote.
class Cover extends StatefulWidget {
  const Cover({super.key, required this.child});

  final Widget child;

  @override
  State<Cover> createState() => _CoverState();
}

class _CoverState extends State<Cover> {
  final _scope = FocusScopeNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scope.requestFocus());
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope(node: _scope, child: widget.child);
}

/// Between two episodes: what comes next, and whether anyone is still there to see it.
class UpNext extends StatelessWidget {
  const UpNext({super.key, required this.next, required this.state, required this.onPlay});

  static const _picture = Size(368, 207);

  /// Above and below, in a small window.
  static const _least = 12.0;

  final BaseItemDto next;
  final QueuePlayerState state;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) => Container(
    alignment: Alignment.center,
    padding: Room.of(context).isAmple ? null : Room.marginsOf(context, top: _least, bottom: _least),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text(_heading, style: TextStyles.heading.copyWith(color: state.isAskingToGoOn ? null : Palette.textMuted)),
        // In a low window it gives way to the words and the buttons.
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Sizes.radius),
              child: SizedBox.fromSize(
                size: _picture,
                child: ArtworkImage(artwork: next.wide, width: _picture.width, icon: AppIcons.movie),
              ),
            ),
          ),
        ),
        Text(
          next.name ?? '',
          style: TextStyles.display,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        FactsLine(facts: formatFacts(next), style: TextStyles.small),
        const SizedBox(height: 10),
        ButtonRow(
          isAutofocused: true,
          actions: [
            RowAction(
              label: state.isAskingToGoOn ? t('keep_watching') : t('play'),
              icon: AppIcons.play,
              onSelect: onPlay,
            ),
            RowAction(label: t('back'), onSelect: () => Navigator.of(context).pop()),
          ],
        ),
      ],
    ),
  );

  String get _heading {
    if (state.isAskingToGoOn) {
      return t('still_watching');
    }

    return state.secondsLeft == null
        ? t('next_episode')
        : t('up_next', {'time': formatClock(Duration(seconds: state.secondsLeft!))});
  }
}

/// In the place of a picture that is in the small window, see [SmallWindow.takesApp].
class PictureElsewhere extends StatelessWidget {
  const PictureElsewhere({super.key, required this.hasSubtitles, required this.onReturn});

  /// Whether somebody has some on. The app draws them, and that window shows nothing but the picture.
  final bool hasSubtitles;
  final Future<void> Function() onReturn;

  @override
  Widget build(BuildContext context) => InMiddle(
    child: Padding(
      padding: Room.marginsOf(context, top: 12, bottom: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Text(
            t(hasSubtitles ? 'small_window_on_without' : 'small_window_on'),
            style: TextStyles.body,
            textAlign: TextAlign.center,
          ),
          ButtonRow(
            kind: RowKind.choices,
            isAutofocused: true,
            actions: [
              RowAction(
                label: t('small_window_back'),
                icon: AppIcons.fullScreen,
                onSelect: () => unawaited(onReturn()),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
