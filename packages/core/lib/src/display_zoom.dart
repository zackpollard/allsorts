import 'dart:math';

/// How much room one screen leaves for drawing everything smaller or larger. Levels are in percent of what is usual
/// there.
class DisplayZoom {
  const DisplayZoom({required this.smallest, required this.largest, this.fitting, this.textScale = 1});

  static const usual = 100;

  /// Nobody has chosen one, so it is as large as suits the window. There is no such thing on a TV.
  static const automatic = 0;
  static const levels = [60, 70, 80, 90, usual, 110, 125, 150, 175, 200, 250, 300];

  /// What the levels were called when there were three. Two still go by it, because the devices of a person tell each
  /// other what was chosen, and those with an older app know no others.
  static const _oldNames = {'larger': 114, 'largest': 128};

  /// Any smaller, and texts can no longer be read from where people sit.
  final int smallest;

  /// Any larger, and what belongs together no longer fits on the screen.
  final double largest;

  /// The level that suits the window. Null on a TV.
  final int? fitting;

  /// How much larger than usual the device draws texts everywhere. Already part of [fitting].
  final double textScale;

  /// What it is until someone chooses.
  int get initial => fitting == null ? usual : automatic;

  /// Null for what is none. Any other percentage counts as the nearest level.
  static int? read(String name) => switch (_oldNames[name] ?? int.tryParse(name)) {
    final int percent => nearest(percent),
    null => null,
  };

  static int nearest(num percent) =>
      levels.reduce((best, level) => (level - percent).abs() < (best - percent).abs() ? level : best);

  static String nameOf(int level) => _oldNames.keys.where((name) => read(name) == level).firstOrNull ?? '$level';

  /// What comes of [chosen] here. It stays chosen for when there is more room, as in a window that is made larger.
  double shown(int chosen) => min((chosen == automatic ? fitting! : chosen).toDouble(), largest);

  /// How much larger texts are at [chosen] than what is around them. Where the device wants them larger than there is room
  /// for, everything grows as far as it can, and from there on they grow alone.
  double textGrowth(int chosen) =>
      chosen == automatic && fitting! > largest ? max(1, usual * textScale / max(usual, largest)) : 1;

  /// The levels that make a difference here, the usual one and the one that is [chosen].
  List<int> choices(int chosen) => [if (initial == automatic) automatic, ..._levelsFor(chosen)];

  Iterable<int> _levelsFor(int chosen) =>
      levels.where((level) => level == chosen || level == usual || level >= smallest && level <= largest);

  int larger(int chosen) =>
      _levelsFor(chosen).firstWhere((level) => shown(level) > shown(chosen), orElse: () => chosen);

  int smaller(int chosen) =>
      _levelsFor(chosen).lastWhere((level) => shown(level) < shown(chosen), orElse: () => chosen);
}
