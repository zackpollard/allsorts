import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'room.dart';
import 'room_text.dart';
import 'section_column.dart';
import 'single_stop.dart';

/// A line that leads on from the lines above it, such as to those that are not shown there.
Section linkSection(BuildContext context, {required String id, required String text, required VoidCallback onSelect}) =>
    Section(
      id: id,
      height: 48 * RoomText.growthOf(context),
      isRow: true,
      builder: (node, {required isAutofocused}) => SingleStop(
        focusNode: node,
        onSelect: onSelect,
        builder: (context, {required isFocused}) => Container(
          padding: Room.marginsOf(context),
          alignment: AlignmentDirectional.centerStart,
          color: isFocused ? Palette.focus : Palette.clear,
          child: Text(
            text,
            style: TextStyles.label.copyWith(color: isFocused ? Palette.onFocus : Palette.accent),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
