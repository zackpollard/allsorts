import 'dart:math';

/// How much room one screen leaves for drawing everything smaller or larger. Levels are in percent of what is usual
/// there.
class DisplayZoom {
  const DisplayZoom({required this.smallest, required this.largest});

  static const usual = 100;
  static const levels = [60, 70, 80, 90, usual, 110, 125, 150, 175, 200, 250, 300];

  /// What the levels were called when there were three. Two still go by it, because the devices of a person tell each
  /// other what was chosen, and those with an older app know no others.
  static const _oldNames = {'larger': 114, 'largest': 128};

  /// Any smaller, and texts can no longer be read from where people sit.
  final int smallest;

  /// Any larger, and what belongs together no longer fits on the screen.
  final double largest;

  /// Null for what is none. Any other percentage counts as the nearest level.
  static int? read(String name) => switch (_oldNames[name] ?? int.tryParse(name)) {
    final int percent => levels.reduce(
      (best, level) => (level - percent).abs() < (best - percent).abs() ? level : best,
    ),
    null => null,
  };

  static String nameOf(int level) => _oldNames.keys.where((name) => read(name) == level).firstOrNull ?? '$level';

  /// What comes of [chosen] here. It stays chosen for when there is more room, as in a window that is made larger.
  double shown(int chosen) => min(chosen.toDouble(), largest);

  /// The levels that make a difference here, the usual one and the one that is [chosen].
  List<int> choices(int chosen) => [
    for (final level in levels)
      if (level == chosen || level == usual || level >= smallest && level <= largest) level,
  ];

  int larger(int chosen) => choices(chosen).firstWhere((level) => level > chosen, orElse: () => chosen);

  int smaller(int chosen) => choices(chosen).lastWhere((level) => level < shown(chosen), orElse: () => chosen);
}
