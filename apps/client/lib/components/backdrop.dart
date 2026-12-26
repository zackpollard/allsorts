import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../scope.dart';
import '../theme.dart';
import 'artwork_image.dart';
import 'edges.dart';
import 'observe.dart';
import 'room.dart';
import 'tv_canvas.dart';
import 'under_top.dart';

/// As a part of a TV.
const _size = Size(960, 540);

/// Of the height of a narrow page.
const _narrowShare = 0.5;

/// Wide enough behind the fade that a sharper picture would not show.
const _pictureWidth = 1000.0;

/// The picture behind a screen, for those who want one. Waits until the highlight rests before changing.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.artwork, this.isAtOnce = false});

  final Artwork? artwork;

  /// Whether it is about no highlight that could move on, so that there is nothing to wait for.
  final bool isAtOnce;

  @override
  Widget build(BuildContext context) => Observe(
    SessionScope.of(context).preferences.hasBackdrops,
    builder: (context, isShown) =>
        isShown ? _Picture(artwork: artwork, isAtOnce: isAtOnce) : const ColoredBox(color: Palette.background),
  );
}

class _Picture extends StatefulWidget {
  const _Picture({required this.artwork, required this.isAtOnce});

  final Artwork? artwork;
  final bool isAtOnce;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  late Artwork? _shown = widget.artwork;
  Timer? _change;

  @override
  void didUpdateWidget(_Picture old) {
    super.didUpdateWidget(old);
    if (widget.artwork == old.artwork) {
      return;
    }

    _change?.cancel();
    _change = Timer(widget.isAtOnce ? Duration.zero : backdropDelay, () => unawaited(_show(widget.artwork)));
  }

  double get _width => switch (_narrowHeight) {
    final double height => height * _size.aspectRatio,
    null => _pictureWidth * TvCanvas.growth(context),
  };

  /// Null in a room of any other form.
  double? get _narrowHeight => Room.of(context).isNarrow ? MediaQuery.sizeOf(context).height * _narrowShare : null;

  /// Loads the picture first, so it never fades in half finished.
  Future<void> _show(Artwork? artwork) async {
    if (artwork != null) {
      await precacheImage(artworkProvider(context, artwork, _width), context, onError: (_, _) {});
    }
    if (mounted && artwork == widget.artwork) {
      setState(() => _shown = artwork);
    }
  }

  @override
  void dispose() {
    _change?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final narrowHeight = _narrowHeight;
    final size = narrowHeight == null ? _size * TvCanvas.growth(context) : Size(double.infinity, narrowHeight);
    return BehindEdges(
      child: ColoredBox(
        color: Palette.background,
        child: _WithPage(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Align(
                alignment: AlignmentDirectional.topEnd,
                child: SizedBox.fromSize(
                  size: size,
                  child: AnimatedSwitcher(
                    duration: backdropFade,
                    child: SizedBox.expand(
                      key: ValueKey(_shown),
                      child: _shown == null ? null : ArtworkImage(artwork: _shown, width: _width),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: AlignmentDirectional.topEnd,
                child: SizedBox.fromSize(
                  size: size + const Offset(2, 2),
                  child: narrowHeight == null ? const _FadeBesideWords() : const _FadeBelowWords(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Goes up with the page where that scrolls under a line at its top. The rest of a picture would be a bright stripe there.
class _WithPage extends StatelessWidget {
  const _WithPage({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => switch (PageScroll.of(context)) {
    final ValueListenable<double> length => ValueListenableBuilder(
      valueListenable: length,
      builder: (_, length, child) => Transform.translate(offset: Offset(0, -length), child: child),
      child: RepaintBoundary(child: child),
    ),
    null => child,
  };
}

/// For words at the start of the picture, which is wide enough to be seen beside them.
class _FadeBesideWords extends StatelessWidget {
  const _FadeBesideWords();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: AlignmentDirectional.centerStart,
        end: AlignmentDirectional.centerEnd,
        colors: [Palette.background, Color(0xB3000000 | Palette.ground), Color(0x26000000 | Palette.ground)],
        stops: [0, 0.4, 1],
      ),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x99000000 | Palette.ground), Palette.clear, Palette.background],
          stops: [0, 0.3, 1],
        ),
      ),
    ),
  );
}

/// For words across the lower half of the picture. There, muted ones can be read over a white one as well.
class _FadeBelowWords extends StatelessWidget {
  const _FadeBelowWords();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0x66000000 | Palette.ground),
          Palette.clear,
          Color(0xCC000000 | Palette.ground),
          Palette.background,
        ],
        stops: [0, 0.25, 0.5, 0.96],
      ),
    ),
  );
}
