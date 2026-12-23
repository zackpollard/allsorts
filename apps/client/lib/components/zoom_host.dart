import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../scope.dart';
import 'observe.dart';
import 'tv_canvas.dart';

/// Draws everything as large as someone chose.
class ZoomHost extends StatefulWidget {
  const ZoomHost({super.key, required this.level, required this.child});

  /// In percent, see [DisplayZoom].
  final Observable<int> level;
  final Widget child;

  /// What the screen has room for now.
  static DisplayZoom roomOf(BuildContext context) => context.findAncestorStateOfType<_ZoomHostState>()!._room;

  @override
  State<ZoomHost> createState() => _ZoomHostState();
}

class _ZoomHostState extends State<ZoomHost> {
  late final bool _isAtDesk = ServicesScope.of(context).platform.isAtDesk;

  DisplayZoom get _room => TvCanvas.roomOn(context.size!, isAtDesk: _isAtDesk);

  @override
  Widget build(BuildContext context) => Observe(
    widget.level,
    builder: (context, level) => TvCanvas(zoom: level, isAtDesk: _isAtDesk, child: widget.child),
  );
}
