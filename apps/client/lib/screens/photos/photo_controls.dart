import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../theme.dart';

/// Name, date and number of a picture, with buttons when they are asked for.
class PhotoControls extends StatelessWidget {
  const PhotoControls({
    super.key,
    required this.item,
    required this.position,
    required this.total,
    required this.focusNode,
    required this.onPress,
    this.actions,
  });

  /// Null while pictures pass by too fast to know what they are.
  final BaseItemDto? item;

  /// Counted from 0. Null while its place is not known.
  final int? position;
  final int total;
  final FocusNode focusNode;

  /// Called for every press on a button or along them.
  final VoidCallback onPress;

  /// Null for the text alone.
  final List<RowAction>? actions;

  @override
  Widget build(BuildContext context) {
    final taken = item?.takenAt;
    final detail = [if (taken != null) formatDateTime(taken), ?item?.album].join('  ·  ');
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        padding: const EdgeInsets.fromLTRB(Sizes.gutter, 70, Sizes.gutter, 30),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Palette.clear, Palette.scrim],
            stops: [0, 0.6],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 30,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item?.name ?? '', style: TextStyles.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (detail.isNotEmpty)
                        Text(detail, style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                if (position != null && total > 1)
                  Text(
                    t('number_of', {'number': formatNumber(position! + 1), 'total': formatNumber(total)}),
                    style: TextStyles.label.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
              ],
            ),
            if (actions case final List<RowAction> actions) ...[
              const SizedBox(height: 14),
              ButtonRow(
                focusNode: focusNode,
                actions: actions,
                isQuiet: true,
                onPress: (_) {
                  onPress();
                  return false;
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Says what the keys do while looking closely.
class PhotoHint extends StatelessWidget {
  const PhotoHint({super.key});

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: Container(
      margin: const EdgeInsets.only(bottom: 30),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(color: Palette.scrim, borderRadius: BorderRadius.circular(Sizes.radius)),
      child: Text(t('zoom_hint'), style: TextStyles.small.copyWith(color: Palette.text)),
    ),
  );
}
