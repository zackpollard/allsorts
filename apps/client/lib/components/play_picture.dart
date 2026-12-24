import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../icons.dart';
import '../theme.dart';
import 'pressable.dart';

/// A picture that plays at once when it is pressed, with a sign on it that says so. What is around it opens a page
/// instead. For a mouse and fingers only: keys press both as one.
class PlayPicture extends StatelessWidget {
  const PlayPicture({super.key, required this.name, required this.onPlay, required this.child});

  static const _sign = 34.0;

  /// Of what it plays.
  final String name;
  final VoidCallback onPlay;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: t('play_episode', {'episode': name}),
    excludeSemantics: true,
    onTap: onPlay,
    child: Pressable(
      onPress: onPlay,
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          const PositionedDirectional(
            start: 8,
            // Above the line that says how far it is.
            bottom: 20,
            child: SizedBox.square(
              dimension: _sign,
              child: DecoratedBox(
                decoration: BoxDecoration(color: Palette.scrim, shape: BoxShape.circle),
                child: Icon(AppIcons.play, size: 22, color: Palette.text),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
