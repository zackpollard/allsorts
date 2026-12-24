import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../components/edges.dart';
import '../../components/room.dart';

/// How the controls of a video lie.
enum ControlsForm {
  /// At the lower edge of the picture, for keys and for a mouse. All of the app that is on a TV.
  bar,

  /// All over the picture, where fingers reach them.
  over,

  /// Below the picture, where they stay.
  below,
}

/// Where the picture of a video is on a page, and its controls. They stand below it where it leaves enough, and else they
/// lie over it.
@immutable
class VideoStage {
  const VideoStage._(this.form, this.picture, this.rest);

  /// On a page of this [size], in its units. A picture is as wide as the page and no lower than one of 16:9, so that the
  /// controls of most films are in the same place. [aspect] is how wide the picture is for its height, and null while
  /// nobody knows. A page that [isFilled] shows nothing but the picture. At a desk the pointer brings the controls, so
  /// there only a page that [isSmall] has them below it.
  factory VideoStage.on(
    Size size, {
    double top = 0,
    double? aspect,
    Rect? hinge,
    bool isFilled = false,
    bool isSmall = true,
    required bool isTouched,
  }) {
    final page = Offset.zero & size;
    final whole = VideoStage._(isTouched ? ControlsForm.over : ControlsForm.bar, page, Rect.zero);
    if (isFilled || !isTouched && !isSmall) {
      return whole;
    }

    final fold = hinge != null && hinge.width > hinge.height && hinge.top > top ? hinge : null;
    final height = size.width / min(_widest, aspect ?? _widest);
    final (end, start) = fold == null ? (top + height, top + height) : (fold.top, fold.bottom);
    return size.height - start < _least
        ? whole
        : VideoStage._(
            ControlsForm.below,
            Rect.fromLTRB(0, top, size.width, end),
            Rect.fromLTRB(0, start, size.width, size.height),
          );
  }

  /// On the page around [context].
  factory VideoStage.of(
    BuildContext context, {
    required double? aspect,
    required bool isFilled,
    required bool isTouched,
  }) => VideoStage.on(
    MediaQuery.sizeOf(context),
    top: WithinEdges.of(context).top,
    aspect: aspect,
    hinge: Room.hingeOf(context),
    isFilled: isFilled,
    isSmall: !Room.of(context).isWide,
    isTouched: isTouched,
  );

  /// All of a TV, and of a window in front of other apps.
  factory VideoStage.whole(BuildContext context) =>
      VideoStage._(ControlsForm.bar, Offset.zero & MediaQuery.sizeOf(context), Rect.zero);

  /// How much a picture has to leave below it for the controls to stand there.
  static const _least = 300.0;
  static const _widest = 16 / 9;

  final ControlsForm form;
  final Rect picture;

  /// What there is below it, down to the edge of the page. Empty where the controls lie on the picture.
  final Rect rest;

  bool get isBelow => form == ControlsForm.below;

  bool get isBar => form == ControlsForm.bar;

  @override
  bool operator ==(Object other) =>
      other is VideoStage && other.form == form && other.picture == picture && other.rest == rest;

  @override
  int get hashCode => Object.hash(form, picture, rest);
}
