import 'dart:math';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'edges.dart';

/// How much room a page has from side to side. That says what form it takes.
enum RoomStep { narrow, middle, wide }

/// The room a page has, and the sizes that go with it. A phone, half a tablet, a small window of a computer and a high
/// zoom level are all the same to a page. A TV always has all the room there is, and the sizes in [Sizes].
@immutable
class Room {
  const Room({this.step = RoomStep.wide, this.isLow = false, this.hasColumn = false, this.isBesidePlaces = false});

  /// Of a [canvas], in its units. Part of a unit is nothing but the arithmetic of a zoom level.
  factory Room.on(Size canvas) => Room(
    step: switch (canvas.width.round()) {
      < _middleFrom => RoomStep.narrow,
      < _wideFrom => RoomStep.middle,
      _ => RoomStep.wide,
    },
    isLow: canvas.height.round() < _lowBelow,
    hasColumn: canvas.height.round() < _lowBelow && canvas.width.round() >= _middleFrom + column,
  );

  static const _middleFrom = 600;
  static const _wideFrom = 1000;
  static const _lowBelow = 480;

  final RoomStep step;

  /// Whether there is so little from top to bottom that rows matter more than what stands above them, as on a phone that
  /// lies on its side.
  final bool isLow;

  /// Whether the way back stands in a [column] beside a page that is low, which still leaves that enough.
  final bool hasColumn;

  /// Whether the places of the app stand beside the page, so that nothing is above it. See [besidePlaces].
  final bool isBesidePlaces;

  /// The same for a page of the first screen where that is low.
  Room get besidePlaces => Room(step: step, isLow: isLow, hasColumn: hasColumn, isBesidePlaces: true);

  bool get isNarrow => step == RoomStep.narrow;

  bool get isWide => step == RoomStep.wide;

  /// Whether cards are smaller and closer together than on a TV.
  bool get isTight => isLow || isNarrow;

  /// Beside everything on a page. See [marginsOf].
  double get margin => switch (step) {
    _ when isLow => 20,
    RoomStep.narrow => 16,
    RoomStep.middle => 32,
    RoomStep.wide => Sizes.gutter,
  };

  /// Whether there is as much as a TV has.
  bool get isAmple => isWide && !isLow;

  /// Whether the way back has a line of its own above a page, with what is in the corner of the screen. Else it stands
  /// beside the page: in the margin where that has room for it, or in a [column].
  bool get hasLine => !isWide && !hasColumn;

  /// Above that line.
  static const lineTop = 6.0;

  /// Beside a low page, for the places of the first one and for the way back from the others.
  static const column = 76.0;

  /// Above the title of a page of its own.
  double get titleTop => switch (this) {
    _ when hasLine => lineTop + Sizes.corner,
    _ when hasColumn => 16,
    _ => Sizes.titleTop,
  };

  /// Above the places of the first screen.
  double get barTop => isAmple ? 24 : lineTop + 3;

  /// See [Sizes.topBar].
  double get topBar => switch (this) {
    _ when isAmple => Sizes.topBar,
    _ when isBesidePlaces => lineTop,
    _ => lineTop + Sizes.corner + 8,
  };

  /// Above what a page of the first screen begins with, where that is no row of buttons.
  double get headTop => topBar + 14;

  double get cardGap => isTight ? 12 : Sizes.cardGap;

  Size get poster => isTight ? const Size(112, 168) : Sizes.poster;

  Size get wide => switch (this) {
    Room(isLow: true) => const Size(200, 112),
    Room(step: RoomStep.narrow) => const Size(228, 128),
    _ => Sizes.wide,
  };

  /// See [Sizes.strip].
  Size get strip => Size(wide.width, Sizes.strip.height);

  Size get square => switch (this) {
    Room(isLow: true) => const Size(128, 128),
    Room(step: RoomStep.narrow) => const Size(136, 136),
    _ => Sizes.square,
  };

  Size get portrait => isTight ? const Size(104, 136) : Sizes.portrait;

  /// Whoever asks is only built again when the answer is another one, and not with every point that a window is pulled.
  static Room of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RoomScope>()?.room ?? const Room();

  /// What a page keeps free at its sides: the margin, and beyond it what the system has there. Something with an [inset]
  /// of its own, such as a row that is lit up a little further than its words go, takes that much less. What fills the
  /// screen says how much it keeps free at the [top] and the [bottom], and gets more where the system has more there.
  static EdgeInsetsDirectional marginsOf(BuildContext context, {double inset = 0, double? top, double? bottom}) {
    final edges = WithinEdges.of(context);
    final margin = max(0.0, of(context).margin - inset);
    return EdgeInsetsDirectional.only(
      start: margin + edges.start,
      top: top == null ? 0 : max(top, edges.top),
      end: margin + edges.end,
      bottom: bottom == null ? 0 : max(bottom, edges.bottom),
    );
  }

  /// The same for where time runs from left to right, whatever people read.
  static EdgeInsets sidesOf(BuildContext context, {double inset = 0, double? top, double? bottom}) =>
      marginsOf(context, inset: inset, top: top, bottom: bottom).resolve(Directionality.of(context));

  /// Where the screen is folded or has a gap, in units of the canvas, so that nothing should lie across it. Null on almost
  /// every one.
  static Rect? hingeOf(BuildContext context) =>
      MediaQuery.displayFeaturesOf(context).where(_dividesPages).firstOrNull?.bounds;

  /// A fold that lies flat cannot be seen.
  static bool _dividesPages(DisplayFeature feature) =>
      feature.type == DisplayFeatureType.hinge ||
      feature.type == DisplayFeatureType.fold && feature.state == DisplayFeatureState.postureHalfOpened;

  @override
  bool operator ==(Object other) =>
      other is Room &&
      other.step == step &&
      other.isLow == isLow &&
      other.hasColumn == hasColumn &&
      other.isBesidePlaces == isBesidePlaces;

  @override
  int get hashCode => Object.hash(step, isLow, hasColumn, isBesidePlaces);
}

/// One column in the middle of a page. It is no wider than reads well, and keeps clear of the sides where there is less.
class PageColumn extends StatelessWidget {
  const PageColumn({super.key, required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: Room.marginsOf(context),
    child: Center(
      child: SizedBox(width: width, child: child),
    ),
  );
}

/// One column in the middle of a page, all of it always in sight: where there is no room for that, it is drawn smaller.
class WholeColumn extends StatelessWidget {
  const WholeColumn({super.key, required this.child});

  /// Above and below it.
  static const _least = 10.0;

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: Room.marginsOf(context, top: _least, bottom: _least),
    child: LayoutBuilder(
      builder: (context, room) => FittedBox(
        fit: BoxFit.scaleDown,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: room.maxWidth),
          child: child,
        ),
      ),
    ),
  );
}

class RoomScope extends InheritedWidget {
  const RoomScope({super.key, required this.room, required super.child});

  final Room room;

  @override
  bool updateShouldNotify(RoomScope old) => room != old.room;
}
