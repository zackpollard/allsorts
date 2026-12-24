import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'edges.dart';

/// Lays everything out on a canvas and scales it to the screen. On a TV the canvas is usually 1280 units wide. Where the
/// screen is wider than a TV the canvas is too, because pages need the height. Where people are near it has as many units
/// as the screen has points at 100 %, so that a larger window shows more, and pages take the form that suits it. Unless
/// someone chose a level, a larger window shows it larger too.
///
/// A smaller canvas makes everything on it larger: texts, pictures and buttons alike.
class TvCanvas extends StatelessWidget {
  const TvCanvas({
    super.key,
    this.zoom = DisplayZoom.usual,
    this.isNear = false,
    this.windowButtons,
    required this.child,
  });

  static const _smallestZoom = 80;
  static const _smallestNearZoom = 60;

  /// The window that 100 % suits best.
  static const _usualWindow = Size(1280, 800);

  /// How much of what a window is larger than that goes into the size of what is in it. The rest is room for more. With
  /// 0 a page gets lost on a large screen, and with 1 it only becomes a larger picture of the same.
  static const _shareOfGrowth = 0.7;

  /// In percent, or [DisplayZoom.automatic]. More than there is room for on the screen comes to as much as there is.
  final int zoom;

  /// See [ClientPlatform.isNear].
  final bool isNear;

  /// See [ClientPlatform.windowButtons]. What is on the canvas gets them as [WindowButtons], and what else the system has
  /// in front of the app from [MediaQuery], all in units of the canvas.
  final Rect? windowButtons;
  final Widget child;

  /// With [textScale] for how much larger than usual this computer draws texts everywhere.
  static DisplayZoom roomOn(Size screen, {required bool isNear, double textScale = 1}) => DisplayZoom(
    smallest: isNear ? _smallestNearZoom : _smallestZoom,
    largest:
        100 *
        _fit(isNear ? Sizes.smallestNearCanvas : Sizes.smallestCanvas, screen) /
        _usualScale(screen, isNear: isNear),
    fitting: isNear
        ? DisplayZoom.nearest(100 * textScale * pow(max(1, _fit(_usualWindow, screen)), _shareOfGrowth))
        : null,
  );

  /// How many points of the screen a unit usually takes.
  static double _usualScale(Size screen, {required bool isNear}) => isNear ? 1 : _fit(Sizes.canvas, screen);

  static double _fit(Size canvas, Size screen) => min(screen.width / canvas.width, screen.height / canvas.height);

  /// How much lower the canvas is than the usual one of a TV. Large pictures give way by this, so that the words beside
  /// them still fit.
  static double missingHeight(BuildContext context) => max(0, Sizes.canvas.height - MediaQuery.sizeOf(context).height);

  /// How much larger the canvas is than the usual one of a TV, and at least 1. What fills a part of the screen, and not
  /// a number of units, grows by this.
  static double growth(BuildContext context) => max(1, _fit(Sizes.canvas, MediaQuery.sizeOf(context)));

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // A window that is put away can have no size at all.
      final screen = constraints.biggest.isEmpty ? Sizes.canvas : constraints.biggest;
      final media = MediaQuery.of(context);
      final room = roomOn(screen, isNear: isNear, textScale: media.textScaler.scale(1));
      final scale = _usualScale(screen, isNear: isNear) * room.shown(zoom) / 100;
      final size = screen / scale;
      return FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: size,
          child: MediaQuery(
            data: media.copyWith(
              size: size,
              devicePixelRatio: media.devicePixelRatio * scale,
              textScaler: TextScaler.noScaling,
              padding: media.padding / scale,
              viewPadding: media.viewPadding / scale,
              viewInsets: media.viewInsets / scale,
            ),
            child: WindowButtons(
              place: switch (windowButtons) {
                final Rect place => place.topLeft / scale & place.size / scale,
                null => null,
              },
              child: child,
            ),
          ),
        ),
      );
    },
  );
}
