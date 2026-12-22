import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../icons.dart';
import '../theme.dart';

/// The sign for how it stands with a title or a season. Null where there is nothing to say.
({IconData icon, Color color})? signOf(Standing standing) => switch (standing) {
  Standing.waiting || Standing.approved => (icon: AppIcons.schedule, color: Palette.text),
  Standing.loading => (icon: AppIcons.onItsWay, color: Palette.accent),
  Standing.partlyThere => (icon: AppIcons.partlyThere, color: Palette.text),
  Standing.there => (icon: AppIcons.play, color: Palette.text),
  _ => null,
};
