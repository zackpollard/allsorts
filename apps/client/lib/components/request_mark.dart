import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import 'item_card.dart';
import 'observe.dart';

/// The sign on the picture of something outside our library: how it stands with it, and how far a download is.
/// Follows [Requests.revision] by itself.
class RequestMark extends StatelessWidget {
  const RequestMark({super.key, required this.item});

  final BaseItemDto item;

  /// What the sign says to a screen reader. The caption below the card says all the others.
  String? _describeSign(Standing standing) => standing == Standing.there ? t('in_library') : null;

  @override
  Widget build(BuildContext context) {
    final requests = SessionScope.of(context).requests;
    return Observe(
      requests.revision,
      builder: (_, _) {
        final Report(:standing, :download) = requests.reportOf(item);
        return Stack(
          children: [
            if (signOf(standing) case (:final icon, :final color))
              PositionedDirectional(
                top: 8,
                end: 8,
                child: DecoratedBox(
                  decoration: const BoxDecoration(color: Palette.scrim, shape: BoxShape.circle),
                  child: Icon(icon, size: 24, color: color, semanticLabel: _describeSign(standing)),
                ),
              ),
            if (download?.progress case final double progress when standing == Standing.loading)
              Positioned(left: 8, right: 8, bottom: 8, child: ProgressLine(progress: progress)),
          ],
        );
      },
    );
  }
}

/// The sign for how it stands with a title or a season. Null where there is nothing to say.
({IconData icon, Color color})? signOf(Standing standing) => switch (standing) {
  Standing.waiting || Standing.approved => (icon: AppIcons.schedule, color: Palette.text),
  Standing.loading => (icon: AppIcons.onItsWay, color: Palette.accent),
  Standing.partlyThere => (icon: AppIcons.partlyThere, color: Palette.text),
  Standing.there => (icon: AppIcons.play, color: Palette.text),
  _ => null,
};
