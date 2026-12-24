import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../components/room.dart';
import '../../components/room_text.dart';

/// What the words on a page about one thing begin with, where that is as high as they need. Above it stands the way back,
/// and on a page that is not low the picture behind them is to be seen there. It ends in the same place however many lines
/// it has, as long as they fit.
class UnderSky extends StatelessWidget {
  const UnderSky({super.key, required this.child});

  /// Of the height of the page. Large texts need it for themselves.
  static const _share = 0.27;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    final sky = MediaQuery.sizeOf(context).height * _share / RoomText.growthOf(context);
    return Container(
      constraints: BoxConstraints(minHeight: room.isLow ? 0 : max(room.titleTop, sky)),
      padding: EdgeInsets.only(top: room.titleTop),
      alignment: AlignmentDirectional.bottomStart,
      child: child,
    );
  }
}
