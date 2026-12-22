import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../constants.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';

/// The picture of an album, or of the album a song is on.
class Cover extends StatelessWidget {
  const Cover({super.key, required this.item, required this.size});

  final BaseItemDto item;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(Sizes.radius),
    child: SizedBox.square(
      dimension: size,
      child: ArtworkImage(artwork: item.poster, width: size, icon: AppIcons.album),
    ),
  );
}

/// The colours of a cover behind a whole screen. The server does the blurring, so all the TV has to
/// do is stretch a tiny picture.
class CoverGlow extends StatefulWidget {
  const CoverGlow({super.key, required this.artwork, this.shade = const Color(0xFF5A5A5A)});

  final Artwork? artwork;

  /// How much of the colours is left, so that text stays easy to read.
  final Color shade;

  @override
  State<CoverGlow> createState() => _CoverGlowState();
}

class _CoverGlowState extends State<CoverGlow> {
  static const _width = 80;
  static const _blur = 12;

  Artwork? _shown;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_show()));
  }

  @override
  void didUpdateWidget(CoverGlow old) {
    super.didUpdateWidget(old);
    if (old.artwork?.tag != widget.artwork?.tag) {
      unawaited(_show());
    }
  }

  /// Loads the picture first, so that it fades in whole.
  Future<void> _show() async {
    final artwork = widget.artwork;
    if (!mounted) {
      return;
    }

    if (artwork != null) {
      await precacheImage(_provider(artwork), context, onError: (_, _) {});
    }
    if (mounted && artwork?.tag == widget.artwork?.tag) {
      setState(() => _shown = artwork);
    }
  }

  ImageProvider _provider(Artwork artwork) =>
      NetworkImage('${artwork.uri(SessionScope.of(context).client, width: _width, blur: _blur)}');

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return RepaintBoundary(
      child: ColoredBox(
        color: Palette.background,
        child: AnimatedSwitcher(
          duration: backdropFade,
          child: SizedBox.expand(
            key: ValueKey(shown?.tag),
            child: shown == null
                ? null
                : Image(
                    image: _provider(shown),
                    fit: BoxFit.cover,
                    color: widget.shade,
                    colorBlendMode: BlendMode.modulate,
                    filterQuality: FilterQuality.medium,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
          ),
        ),
      ),
    );
  }
}
