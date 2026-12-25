import 'package:flutter/widgets.dart';

import 'room.dart';

/// What [read] finds out about [text] when it is drawn as a [Text] with this [style] in what is [around], in no more than
/// so many [lines].
T measureText<T>(
  String text,
  TextStyle style,
  BuildContext around,
  T Function(TextPainter text) read, {
  double width = double.infinity,
  int? lines,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(
        around,
      ).style.merge(style).copyWith(fontWeight: MediaQuery.boldTextOf(around) ? FontWeight.bold : null),
    ),
    textScaler: MediaQuery.textScalerOf(around),
    textDirection: Directionality.of(around),
    maxLines: lines,
  )..layout(maxWidth: width);
  final found = read(painter);
  painter.dispose();
  return found;
}

/// Draws the texts of a TV as large as suits the [room]. Every text is given the size it has on a TV, and large ones give
/// way more than small ones.
class RoomText extends TextScaler {
  const RoomText._(this.room, this.growth);

  /// None at all on a TV.
  static TextScaler scaler(Room room, {required double growth}) =>
      room == const Room() && growth == 1 ? TextScaler.noScaling : RoomText._(room, growth);

  static const _low = [(13, 13), (15, 14), (17, 16), (18, 16), (21, 18), (30, 24), (46, 30)];
  static const _narrow = [(13, 13), (15, 14), (17, 16), (18, 16), (21, 19), (30, 26), (46, 34)];
  static const _middle = [(21, 21), (30, 28), (46, 40)];
  static const _wide = [(46, 46)];

  final Room room;

  /// See [growthOf].
  final double growth;

  /// How much larger texts are than they should be in this room, because the device wants them so large that everything
  /// else can no longer grow with them. What has a fixed height for its lines grows by this. 1 on a TV.
  static double growthOf(BuildContext context) => switch (MediaQuery.textScalerOf(context)) {
    final RoomText text => text.growth,
    _ => 1,
  };

  /// Whether they are so large that there is only room for what matters most.
  static bool isLarge(BuildContext context) => growthOf(context) > 1.3;

  List<(int, int)> get _sizes => switch (room) {
    Room(isLow: true) => _low,
    Room(step: RoomStep.narrow) => _narrow,
    Room(step: RoomStep.middle) => _middle,
    Room(step: RoomStep.wide) => _wide,
  };

  @override
  double scale(double fontSize) => _shown(fontSize) * growth;

  double _shown(double size) {
    final sizes = _sizes;
    if (size <= sizes.first.$1) {
      return size;
    }

    final above = sizes.indexWhere((pair) => pair.$1 >= size);
    if (above < 0) {
      final (tv, here) = sizes.last;
      return size * here / tv;
    }

    final (fromTv, fromHere) = sizes[above - 1];
    final (toTv, toHere) = sizes[above];
    return fromHere + (size - fromTv) * (toHere - fromHere) / (toTv - fromTv);
  }

  @override
  double get textScaleFactor => growth;

  @override
  bool operator ==(Object other) => other is RoomText && other.room == room && other.growth == growth;

  @override
  int get hashCode => Object.hash(room, growth);
}
