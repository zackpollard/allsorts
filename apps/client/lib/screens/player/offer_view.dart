import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/room.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';

/// Offers to pass over the intro and the like, to start the next episode, or to stay awake. Stands at the right of the
/// room it is given.
class OfferView extends StatelessWidget {
  const OfferView({
    super.key,
    required this.offer,
    required this.focusNode,
    required this.onAccept,
    required this.onDismiss,
  });

  /// Room a card takes, which is far more than a button to skip.
  static const cardHeight = 140.0;
  static const skipHeight = 58.0;
  static const _pictureWidth = 176.0;

  final Offer offer;
  final FocusNode focusNode;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Align(alignment: Alignment.centerRight, heightFactor: 1, child: _buildOffer());

  Widget _buildOffer() => switch (offer) {
    SkipOffer(:final segment) => ButtonRow(
      focusNode: focusNode,
      actions: [RowAction(label: _describe(segment.type), icon: AppIcons.next, onSelect: onAccept)],
      isOpenEnded: true,
    ),
    NextOffer(:final item, :final secondsLeft) => _Card(
      picture: SizedBox(
        width: _pictureWidth,
        child: ArtworkImage(artwork: item.wide, width: _pictureWidth, icon: AppIcons.movie),
      ),
      line: secondsLeft == null
          ? t('next_episode')
          : t('up_next', {'time': formatClock(Duration(seconds: secondsLeft))}),
      title: captionInSeries(item).title,
      focusNode: focusNode,
      actions: [
        RowAction(label: t('play_now'), icon: AppIcons.play, onSelect: onAccept),
        RowAction(label: t('hide'), onSelect: onDismiss),
      ],
    ),
    SleepOffer(:final secondsLeft) => _Card(
      picture: const AspectRatio(
        aspectRatio: 1,
        child: ColoredBox(
          color: Palette.surfaceRaised,
          child: Icon(AppIcons.sleep, size: 44, color: Palette.accent),
        ),
      ),
      line: t('sleep_timer'),
      title: t('sleep_ends', {'time': formatClock(Duration(seconds: secondsLeft))}),
      focusNode: focusNode,
      actions: [
        RowAction(label: t('sleep_more', {'count': sleepExtension.inMinutes}), onSelect: onAccept),
        RowAction(label: t('hide'), onSelect: onDismiss),
      ],
    ),
  };

  static String _describe(MediaSegmentType type) => switch (type) {
    MediaSegmentType.intro => t('skip_intro'),
    MediaSegmentType.outro => t('skip_credits'),
    MediaSegmentType.recap => t('skip_recap'),
    MediaSegmentType.preview => t('skip_preview'),
    MediaSegmentType.commercial => t('skip_commercial'),
    _ => t('skip'),
  };
}

/// As wide as there is room for, up to what suits it. In a narrow room the words and the buttons need all of that.
class _Card extends StatelessWidget {
  const _Card({
    required this.picture,
    required this.line,
    required this.title,
    required this.actions,
    required this.focusNode,
  });

  final Widget picture;
  final String line;
  final String title;
  final List<RowAction> actions;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => Container(
    width: 470,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
    child: Row(
      spacing: 16,
      children: [
        if (!Room.of(context).isNarrow)
          ClipRRect(
            borderRadius: BorderRadius.circular(Sizes.radius / 2),
            child: SizedBox(height: 99, child: picture),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 3,
            children: [
              Text(line, style: TextStyles.small),
              Text(title, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 7),
              ButtonRow(focusNode: focusNode, actions: actions),
            ],
          ),
        ),
      ],
    ),
  );
}
