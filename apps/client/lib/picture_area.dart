import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

/// How far apart two shapes have to be before they are different ones. The server rounds, by up to 4 %.
const _shapeTolerance = 0.05;

/// The size at which a picture has the right shape. The player counts pixels, and those of DVDs and of many broadcasts
/// are not square. The server makes them square when it scales a video, and otherwise leaves them. So its
/// [aspectRatio] only counts where the two differ.
Size displaySize(Size stored, {required double? aspectRatio}) {
  final isRight = aspectRatio == null || (stored.aspectRatio / aspectRatio - 1).abs() <= _shapeTolerance;
  return stored.isEmpty || isRight ? stored : Size(stored.height * aspectRatio, stored.height);
}

/// Where the picture goes, centred. Zoomed in it reaches past the edges of the screen.
Rect pictureArea({required Size picture, required Size screen, PictureShape shape = PictureShape.fit}) {
  if (picture.isEmpty || shape == PictureShape.stretch) {
    return Offset.zero & screen;
  }

  final (across, down) = (screen.width / picture.width, screen.height / picture.height);
  final scale = shape == PictureShape.fit ? min(across, down) : max(across, down);
  return Alignment.center.inscribe(picture * scale, Offset.zero & screen);
}
