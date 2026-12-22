import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';

/// Offers to pass over the intro and the like, or to start the next episode.
class OfferView extends StatelessWidget {
  const OfferView({
    super.key,
    required this.offer,
    required this.focusNode,
    required this.onAccept,
    required this.onDismiss,
  });

  /// Room the next episode takes, which is far more than a button to skip.
  static const cardHeight = 140.0;

  final Offer offer;
  final FocusNode focusNode;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => switch (offer) {
    SkipOffer(:final segment) => ButtonRow(
      focusNode: focusNode,
      actions: [RowAction(label: _describe(segment.type), icon: AppIcons.next, onSelect: onAccept)],
      isOpenEnded: true,
    ),
    NextOffer(:final item, :final secondsLeft) => _NextCard(
      item: item,
      secondsLeft: secondsLeft,
      focusNode: focusNode,
      onAccept: onAccept,
      onDismiss: onDismiss,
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

class _NextCard extends StatelessWidget {
  const _NextCard({
    required this.item,
    required this.secondsLeft,
    required this.focusNode,
    required this.onAccept,
    required this.onDismiss,
  });

  static const _picture = Size(176, 99);

  final BaseItemDto item;
  final int? secondsLeft;
  final FocusNode focusNode;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final caption = captionInSeries(item);
    return Container(
      width: 470,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
      child: Row(
        spacing: 16,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Sizes.radius / 2),
            child: SizedBox.fromSize(
              size: _picture,
              child: ArtworkImage(artwork: item.wide, width: _picture.width, icon: AppIcons.movie),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  secondsLeft == null
                      ? t('next_episode')
                      : t('up_next', {'time': formatClock(Duration(seconds: secondsLeft!))}),
                  style: TextStyles.small,
                ),
                Text(caption.title, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 7),
                ButtonRow(
                  focusNode: focusNode,
                  actions: [
                    RowAction(label: t('play_now'), icon: AppIcons.play, onSelect: onAccept),
                    RowAction(label: t('hide'), onSelect: onDismiss),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
