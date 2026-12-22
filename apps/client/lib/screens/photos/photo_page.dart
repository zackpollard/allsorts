import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/spinner.dart';
import '../../components/zoom_box.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';
import 'photo_grid.dart';
import 'photo_loader.dart';

/// Pictures look best with nothing around them.
const photoBackground = Color(0xFF000000);

/// One picture over the whole screen. A video shows its picture with a play mark.
class PhotoPage extends StatelessWidget {
  const PhotoPage({super.key, required this.item, required this.loader, this.zoom, this.isRushing = false});

  final BaseItemDto item;
  final PhotoLoader loader;
  final PictureZoom? zoom;

  /// Shows only what is there already.
  final bool isRushing;

  @override
  Widget build(BuildContext context) {
    final picture = loader.getPicture(item);
    final small = _smallPicture(context);
    final closer = (zoom?.isClose ?? false) ? loader.getCloser(item) : null;
    return Stack(
      fit: StackFit.expand,
      children: [
        ZoomBox(
          zoom: zoom,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (small != null) _whole(small),
              if (picture == null)
                const _Broken()
              else if (!isRushing)
                Image(
                  image: picture,
                  fit: BoxFit.contain,
                  semanticLabel: item.name,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const _Broken(),
                  frameBuilder: (_, child, frame, _) =>
                      frame == null && small == null ? const Center(child: Spinner(size: 64)) : child,
                ),
              if (closer != null) _whole(closer),
            ],
          ),
        ),
        if (item.type == BaseItemKind.video) const Center(child: _PlayMark()),
      ],
    );
  }

  Widget _whole(ImageProvider picture) => Image(
    image: picture,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
  );

  /// The picture from the grid stands in while the large one loads, if it is still at hand.
  ImageProvider? _smallPicture(BuildContext context) {
    final artwork = item.wide;
    final small = artwork == null ? null : artworkProvider(context, artwork, PhotoTile.pictureWidth);
    return small != null && PaintingBinding.instance.imageCache.containsKey(small) ? small : null;
  }
}

class _Broken extends StatelessWidget {
  const _Broken();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: photoBackground,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          const Icon(AppIcons.photo, size: 64, color: Palette.textMuted),
          Text(t('photo_broken'), style: TextStyles.body),
        ],
      ),
    ),
  );
}

class _PlayMark extends StatelessWidget {
  const _PlayMark();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(color: Palette.scrim, shape: BoxShape.circle),
    child: Padding(
      padding: EdgeInsets.all(20),
      child: Icon(AppIcons.play, size: 72, color: Palette.text),
    ),
  );
}
