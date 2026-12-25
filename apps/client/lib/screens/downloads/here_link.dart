import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/fitted_line.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/section_column.dart';
import '../../components/single_stop.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';
import 'here_view.dart';

/// `18 titles · 23 GB · 2 on their way`, of what [here] has.
String describeHere(PersonDownloads here) {
  final titles = here.titles;
  final coming = here.wishes.where((wish) => here.sumUp(wish).phase != FetchPhase.done).length;
  return [
    if (titles.isNotEmpty) ...[plural('titles', titles.length), formatSize(here.size)],
    if (coming > 0) plural('download_coming_count', coming),
    if (titles.isEmpty && coming == 0) t('library_empty'),
  ].join(' · ');
}

/// The way to what is on this device, above the libraries.
Section hereLink(BuildContext context, PersonDownloads here) => Section(
  id: 'here',
  height: 86 * RoomText.growthOf(context),
  builder: (node, {required isAutofocused}) => SingleStop(
    focusNode: node,
    onSelect: () => openHere(context),
    builder: (context, {required isFocused}) {
      final color = isFocused ? Palette.onFocus : Palette.text;
      return Semantics(
        button: true,
        child: Container(
          margin: Room.marginsOf(context).add(const EdgeInsets.only(bottom: 18)),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: isFocused ? Palette.focus : Palette.surfaceRaised,
            borderRadius: BorderRadius.circular(Sizes.radius),
          ),
          child: Row(
            spacing: 18,
            children: [
              Icon(AppIcons.downloaded, size: 28, color: isFocused ? color : Palette.accent),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedLine(t('on_this_device'), style: TextStyles.label.copyWith(color: color)),
                    FittedLine(
                      describeHere(here),
                      style: TextStyles.small.copyWith(color: isFocused ? Palette.surfaceRaised : null),
                    ),
                  ],
                ),
              ),
              Icon(AppIcons.chevron, size: 22, color: isFocused ? color : Palette.textMuted),
            ],
          ),
        ),
      );
    },
  ),
);
