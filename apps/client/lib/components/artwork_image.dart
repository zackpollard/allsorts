import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../scope.dart';
import '../theme.dart';

/// Rounded up, so that nearly equal sizes share one download.
const _widthStep = 80;

/// A picture from the server at the size it is shown, or its name when there is none.
class ArtworkImage extends StatelessWidget {
  const ArtworkImage({
    super.key,
    required this.artwork,
    required this.width,
    this.name,
    this.icon,
    this.isWhole = false,
  });

  final Artwork? artwork;
  final double width;
  final String? name;
  final IconData? icon;

  /// Fits all of it in, for a logo, rather than fill the space.
  final bool isWhole;

  @override
  Widget build(BuildContext context) {
    final artwork = this.artwork;
    if (artwork == null) {
      return _Fallback(name: name, icon: icon);
    }

    final image = Image(
      image: artworkProvider(context, artwork, width),
      fit: isWhole ? BoxFit.contain : BoxFit.cover,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => _Fallback(name: name, icon: icon),
    );
    return isWhole
        ? ColoredBox(
            color: Palette.surfaceRaised,
            child: Padding(padding: const EdgeInsets.all(12), child: image),
          )
        : image;
  }
}

ImageProvider artworkProvider(BuildContext context, Artwork artwork, double width) {
  final pixels = width * MediaQuery.devicePixelRatioOf(context);
  final rounded = (pixels / _widthStep).ceil() * _widthStep;
  return NetworkImage('${artwork.uri(SessionScope.of(context).client, width: rounded)}');
}

class _Fallback extends StatelessWidget {
  const _Fallback({this.name, this.icon});

  final String? name;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.surfaceRaised,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          if (icon != null) Icon(icon, size: 34, color: Palette.textMuted),
          if (name != null)
            Text(
              name!,
              style: TextStyles.small,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    ),
  );
}
