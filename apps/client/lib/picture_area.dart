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

/// Between subtitles and whatever they had to move away from.
const _gap = 16.0;

/// Where nothing is in the way of subtitles, and nothing is cut off as the edges of a zoomed video are. [insets] is the
/// room taken by whatever else is there.
Rect findFreeArea(Size screen, {required EdgeInsets insets, required PictureShape shape}) {
  double gap(double taken) => taken > 0 || shape != PictureShape.fit ? _gap : 0;
  final gaps = EdgeInsets.symmetric(horizontal: gap(insets.horizontal), vertical: gap(insets.vertical));
  return (insets + gaps).deflateRect(Offset.zero & screen);
}

/// How something moves, and gets smaller, to where there is room for it.
class Fitting {
  const Fitting({this.scale = 1, this.offset = Offset.zero});

  final double scale;

  /// Added after scaling.
  final Offset offset;

  Rect move(Rect place) => (place.topLeft * scale + offset) & place.size * scale;
}

/// Moves a group as little as it takes to be in what is [free]. It gets smaller only when it does not fit.
Fitting fitGroup(Rect group, {required Rect free}) {
  final scale = min(1.0, min(free.width / group.width, free.height / group.height));
  final size = group.size * scale;
  final place = Offset(
    group.left.clamp(free.left, max(free.left, free.right - size.width)),
    group.top.clamp(free.top, max(free.top, free.bottom - size.height)),
  );
  return Fitting(scale: scale, offset: place - group.topLeft * scale);
}
