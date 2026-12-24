import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../components/room.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';
import 'group_panel.dart';

/// Says over the video why a group stands still, because it was not the viewer here who stopped it.
/// Together with the controls it also tells who is watching.
class GroupBadge extends StatelessWidget {
  const GroupBadge({super.key, required this.group, required this.hasControls, this.top = usualTop});

  static const usualTop = 32.0;
  static const _width = 520.0;

  final Observable<Group?> group;
  final bool hasControls;
  final double top;

  @override
  Widget build(BuildContext context) => Observe(
    group,
    builder: (context, group) {
      final text = group == null ? '' : _describe(group);
      return text.isEmpty
          ? const SizedBox.shrink()
          : Align(
              alignment: Alignment.topLeft,
              child: Container(
                constraints: const BoxConstraints(maxWidth: _width),
                margin: Room.sidesOf(context, top: top),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                decoration: BoxDecoration(color: Palette.scrim, borderRadius: BorderRadius.circular(Sizes.radius)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    const Icon(AppIcons.group, size: 22, color: Palette.accent),
                    Flexible(
                      child: Text(text, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
            );
    },
  );

  String _describe(Group group) {
    final isMoving = group.activity == GroupStateType.playing || group.activity == GroupStateType.idle;
    return [
      if (group.isLost) t('group_lost') else if (!isMoving) describeActivity(group.activity),
      if (hasControls) group.members.join(', '),
    ].join('  ·  ');
  }
}
