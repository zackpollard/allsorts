import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../scope.dart';
import '../theme.dart';
import 'artwork_image.dart';
import 'observe.dart';

/// Wide enough behind the fade that a sharper picture would not show.
const _backdropWidth = 1000.0;

/// The picture behind a screen, for those who want one. Waits until the highlight rests before changing.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.artwork});

  final Artwork? artwork;

  @override
  Widget build(BuildContext context) => Observe(
    SessionScope.of(context).preferences.hasBackdrops,
    builder: (context, isShown) => isShown ? _Picture(artwork: artwork) : const ColoredBox(color: Palette.background),
  );
}

class _Picture extends StatefulWidget {
  const _Picture({required this.artwork});

  final Artwork? artwork;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  late Artwork? _shown = widget.artwork;
  Timer? _change;

  @override
  void didUpdateWidget(_Picture old) {
    super.didUpdateWidget(old);
    if (widget.artwork?.tag == old.artwork?.tag) {
      return;
    }

    _change?.cancel();
    _change = Timer(backdropDelay, () => unawaited(_show(widget.artwork)));
  }

  /// Loads the picture first, so it never fades in half finished.
  Future<void> _show(Artwork? artwork) async {
    if (artwork != null) {
      await precacheImage(artworkProvider(context, artwork, _backdropWidth), context, onError: (_, _) {});
    }
    if (mounted && artwork?.tag == widget.artwork?.tag) {
      setState(() => _shown = artwork);
    }
  }

  @override
  void dispose() {
    _change?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: Palette.background),
      Align(
        alignment: AlignmentDirectional.topEnd,
        child: SizedBox(
          width: 960,
          height: 540,
          child: AnimatedSwitcher(
            duration: backdropFade,
            child: SizedBox.expand(
              key: ValueKey(_shown?.tag),
              child: _shown == null ? null : ArtworkImage(artwork: _shown, width: _backdropWidth),
            ),
          ),
        ),
      ),
      const Align(
        alignment: AlignmentDirectional.topEnd,
        child: SizedBox(
          width: 962,
          height: 542,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                colors: [Palette.background, Color(0xB30A0D13), Color(0x260A0D13)],
                stops: [0, 0.4, 1],
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x990A0D13), Palette.clear, Palette.background],
                  stops: [0, 0.3, 1],
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}
