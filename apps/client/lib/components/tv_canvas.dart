import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';

/// Lays everything out on a canvas and scales it to the screen. On a TV the canvas is usually 1280 units wide. Where the
/// screen is wider than a TV the canvas is too, because pages need the height. At a desk it usually has as many units
/// as the screen has points, so that a larger window shows more.
///
/// A smaller canvas makes everything on it larger: texts, pictures and buttons alike.
class TvCanvas extends StatelessWidget {
  const TvCanvas({super.key, this.zoom = DisplayZoom.usual, this.isAtDesk = false, required this.child});

  static const _smallestZoom = 80;
  static const _smallestDeskZoom = 60;

  /// In percent. More than there is room for on the screen comes to as much as there is.
  final int zoom;

  /// See [ClientPlatform.isAtDesk].
  final bool isAtDesk;
  final Widget child;

  static DisplayZoom roomOn(Size screen, {required bool isAtDesk}) => DisplayZoom(
    smallest: isAtDesk ? _smallestDeskZoom : _smallestZoom,
    largest: 100 * _fit(Sizes.smallestCanvas, screen) / _usualScale(screen, isAtDesk: isAtDesk),
  );

  /// How many points of the screen a unit takes.
  static double _usualScale(Size screen, {required bool isAtDesk}) => isAtDesk ? 1 : _fit(Sizes.canvas, screen);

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
      final room = roomOn(screen, isAtDesk: isAtDesk);
      final scale = _usualScale(screen, isAtDesk: isAtDesk) * room.shown(zoom) / 100;
      final size = screen / scale;
      final media = MediaQuery.of(context);
      return FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: size,
          child: MediaQuery(
            data: media.copyWith(
              size: size,
              devicePixelRatio: media.devicePixelRatio * scale,
              textScaler: TextScaler.noScaling,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}
