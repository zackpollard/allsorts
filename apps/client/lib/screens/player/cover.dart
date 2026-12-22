import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/facts_line.dart';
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
  Widget build(BuildContext context) => FocusScope(
    node: _scope,
    child: ColoredBox(color: Palette.scrim, child: widget.child),
  );
}

/// Between two episodes: what comes next, and whether anyone is still there to see it.
class UpNext extends StatelessWidget {
  const UpNext({super.key, required this.next, required this.state, required this.onPlay});

  static const _picture = Size(368, 207);

  final BaseItemDto next;
  final QueuePlayerState state;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text(_heading, style: TextStyles.heading.copyWith(color: state.isAskingToGoOn ? null : Palette.textMuted)),
        ClipRRect(
          borderRadius: BorderRadius.circular(Sizes.radius),
          child: SizedBox.fromSize(
            size: _picture,
            child: ArtworkImage(artwork: next.wide, width: _picture.width, icon: AppIcons.movie),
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
