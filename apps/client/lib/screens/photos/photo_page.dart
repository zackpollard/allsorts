import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/picture_keeper.dart';
import '../../components/spinner.dart';
import '../../components/zoom_box.dart';
import '../../dev/timing.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';
import 'photo_grid.dart';
import 'photo_loader.dart';

/// Pictures look best with nothing around them.
const photoBackground = Color(0xFF000000);

/// One picture over the whole screen. A video shows its picture with a play mark.
class PhotoPage extends StatelessWidget {
  const PhotoPage({
    super.key,
    required this.item,
    required this.loader,
    this.zoom,
    this.isHeld = false,
    this.problem,
    this.isRushing = false,
  });

  final BaseItemDto item;
  final PhotoLoader loader;
  final PictureZoom? zoom;

  /// See [ZoomBox.isHeld].
  final bool isHeld;

  /// Why it could not be loaded.
  final PictureProblem? problem;

  /// Shows only what is there already.
  final bool isRushing;

  @override
  Widget build(BuildContext context) {
    final picture = loader.getPicture(item);
    final problem = picture == null ? PictureProblem.broken : this.problem;
    final small = _smallPicture(context);
    final closer = (zoom?.isClose ?? false) ? loader.getCloser(item) : null;
    return Stack(
      fit: StackFit.expand,
      children: [
        ZoomBox(
          zoom: zoom,
          isHeld: isHeld,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (small != null) _whole(small),
              if (problem != null)
                _Missing(problem)
              else if (!isRushing)
                Image(
                  image: picture!,
                  fit: BoxFit.contain,
                  semanticLabel: item.name,
                  gaplessPlayback: true,
                  errorBuilder: _hideError,
                  frameBuilder: (context, child, frame, _) {
                    markPicture(context, isThere: frame != null);
                    return frame == null && small == null ? const Center(child: Spinner(size: 64)) : child;
                  },
                ),
              if (closer != null) _whole(closer),
            ],
          ),
        ),
        if (item.type == BaseItemKind.video) const Center(child: PlayMark()),
      ],
    );
  }

  Widget _whole(ImageProvider picture) => Image(
    image: picture,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
    gaplessPlayback: true,
    errorBuilder: _hideError,
  );

  /// Whoever loads the pictures says what went wrong.
  static Widget _hideError(BuildContext context, Object error, StackTrace? stack) => const SizedBox.shrink();

  /// The picture from the grid stands in while the large one loads, if it is still at hand.
  ImageProvider? _smallPicture(BuildContext context) {
    final artwork = item.wide;
    final small = artwork == null ? null : artworkProvider(context, artwork, PhotoTile.pictureWidth);
    return small != null && PaintingBinding.instance.imageCache.containsKey(small) ? small : null;
  }
}

class _Missing extends StatelessWidget {
  const _Missing(this.problem);

  final PictureProblem problem;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: photoBackground,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          const Icon(AppIcons.photo, size: 64, color: Palette.textMuted),
          Text(
            t(problem == PictureProblem.broken ? 'photo_broken' : 'error_server_unreachable'),
            style: TextStyles.body,
          ),
        ],
      ),
    ),
  );
}

/// In the middle of a video among photos.
class PlayMark extends StatelessWidget {
  const PlayMark({super.key});

  static const _icon = 72.0;
  static const _inset = 20.0;

  /// From its middle to its edge.
  static const reach = _icon / 2 + _inset;

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(color: Palette.scrim, shape: BoxShape.circle),
    child: Padding(
      padding: EdgeInsets.all(_inset),
      child: Icon(AppIcons.play, size: _icon, color: Palette.text),
    ),
  );
}
