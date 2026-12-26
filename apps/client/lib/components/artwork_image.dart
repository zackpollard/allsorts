import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../scope.dart';
import '../theme.dart';
import 'server_picture.dart';
import 'stored_picture.dart';

/// Rounded up, so that nearly equal sizes share one download.
const _widthStep = 80;

/// A picture this much narrower than its place looks the same. So one more point does not lead to the next step.
const _close = 0.995;

/// A picture from the server at the size it is shown, or its name when there is none.
class ArtworkImage extends StatelessWidget {
  const ArtworkImage({
    super.key,
    required this.artwork,
    required this.width,
    this.name,
    this.icon,
    this.isWhole = false,
    this.isCard = false,
  });

  final Artwork? artwork;
  final double width;
  final String? name;
  final IconData? icon;

  /// Fits all of it in, for a logo, rather than fill the space.
  final bool isWhole;

  /// See [ServerPicture.isCard].
  final bool isCard;

  @override
  Widget build(BuildContext context) {
    final artwork = this.artwork;
    final fallback = _Fallback(width: width, name: name, icon: icon);
    if (artwork == null) {
      return fallback;
    }

    final image = ServerPicture(
      // The picture of one title never stands in for that of another, only for an older one of its own.
      key: ValueKey(artwork.itemId),
      image: artworkProvider(context, artwork, width),
      fit: isWhole ? BoxFit.contain : BoxFit.cover,
      fallback: fallback,
      isCard: isCard,
    );
    return isWhole
        ? ColoredBox(
            color: Palette.surfaceRaised,
            child: Padding(padding: const EdgeInsets.all(12), child: image),
          )
        : image;
  }
}

/// With [isKept] it stays on this device, which is for what is seen again and again.
ImageProvider artworkProvider(BuildContext context, Artwork artwork, double width, {bool isKept = true}) {
  final pixels = width * MediaQuery.devicePixelRatioOf(context);
  final rounded = (pixels * _close / _widthStep).ceil() * _widthStep;
  final session = SessionScope.of(context);
  final isOutside = readOutsideId(artwork.itemId) != null;
  final uri = isOutside
      // Without an address it fails like any other picture that cannot be had.
      ? session.seerr.pictureUri(artwork.tag, width: rounded) ?? Uri()
      : artwork.uri(session.client, width: rounded);
  return pictureAt(context, uri, isOutside: isOutside, isKept: isKept);
}

/// Of the server of whoever is watching.
ImageProvider pictureAt(BuildContext context, Uri uri, {bool isOutside = false, bool isKept = true}) => StoredPicture(
  uri,
  serverId: SessionScope.of(context).account.serverId,
  isOutside: isOutside,
  isKept: isKept,
  store: ServicesScope.of(context).pictures,
);

class _Fallback extends StatelessWidget {
  const _Fallback({required this.width, this.name, this.icon});

  static const _smallest = 80.0;
  static const _large = 300.0;
  static const _gap = 8.0;

  final double width;
  final String? name;
  final IconData? icon;

  double get _iconSize => switch (width) {
    < _smallest => min(width * 0.55, 28),
    < _large => 34,
    _ => 96,
  };

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.surfaceRaised,
    child: Padding(
      padding: EdgeInsets.all(width < _smallest ? 0 : 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: _gap,
        children: [
          if (icon != null) Icon(icon, size: _iconSize, color: Palette.textMuted),
          if (name case final String name) Flexible(child: _Name(name)),
        ],
      ),
    ),
  );
}

/// In as many lines as there is room for. Where there is none, the icon says enough: the name stands below as well.
class _Name extends StatelessWidget {
  const _Name(this.name);

  static const _most = 3;

  final String name;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      // Nothing is measured for it: a page has many pictures, and all of them begin with this.
      final line = MediaQuery.textScalerOf(context).scale(TextStyles.small.fontSize!) * TextStyles.small.height!;
      if (room.maxHeight < line) {
        return const SizedBox.shrink();
      }

      return Text(
        name,
        style: TextStyles.small,
        textAlign: TextAlign.center,
        maxLines: min(room.maxHeight ~/ line, _most),
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}
