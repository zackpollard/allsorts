import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/section_column.dart';
import '../../components/single_stop.dart';
import '../../components/spinner.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';

/// Says that the server is out of reach, and that what is here plays all the same.
Section awayLine(BuildContext context) => Section(
  id: 'away',
  height: 84 * RoomText.growthOf(context),
  builder: (node, {required isAutofocused}) => _AwayLine(focusNode: node),
);

class _AwayLine extends StatefulWidget {
  const _AwayLine({required this.focusNode});

  final FocusNode focusNode;

  @override
  State<_AwayLine> createState() => _AwayLineState();
}

class _AwayLineState extends State<_AwayLine> {
  late final Session _session = SessionScope.of(context);
  bool _isLooking = false;

  Future<void> _look() async {
    if (_isLooking) {
      return;
    }

    setState(() => _isLooking = true);
    await (_session.client as HereClient).look();
    if (mounted) {
      setState(() => _isLooking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: Room.marginsOf(context).add(const EdgeInsets.only(bottom: 14)),
    child: SingleStop(
      focusNode: widget.focusNode,
      onSelect: () => unawaited(_look()),
      builder: (context, {required isFocused}) {
        final color = isFocused ? Palette.onFocus : Palette.text;
        return Semantics(
          button: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: isFocused ? Palette.focus : Palette.surfaceRaised,
              borderRadius: BorderRadius.circular(Sizes.radius),
            ),
            child: Row(
              spacing: 14,
              children: [
                Icon(AppIcons.cloudOff, size: 24, color: isFocused ? color : Palette.textMuted),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t('away_title', {'server': _session.account.serverName}),
                        style: TextStyles.label.copyWith(color: color),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        t('away_detail'),
                        style: TextStyles.small.copyWith(color: isFocused ? Palette.surfaceRaised : null),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (_isLooking)
                  const Spinner(size: 22)
                else
                  Text(t('try_again'), style: TextStyles.label.copyWith(color: color)),
              ],
            ),
          ),
        );
      },
    ),
  );
}
