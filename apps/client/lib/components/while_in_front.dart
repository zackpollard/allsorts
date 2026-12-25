import 'dart:async';

import 'package:flutter/widgets.dart';

/// Does something from time to time, but not behind another page: what is there, such as a video, needs the line more.
/// Nor on a page that is only kept beside the open one, where nothing moves either.
///
/// Whoever asks which page is in front is built again each time that changes. Here that ends at [child].
class WhileInFront extends StatefulWidget {
  const WhileInFront({
    super.key,
    required this.every,
    required this.onTurn,
    this.catchesUp = false,
    required this.child,
  });

  final Duration every;
  final VoidCallback onTurn;

  /// Whether what came due behind another page is done once as soon as someone is back, and not only with the next turn.
  final bool catchesUp;
  final Widget child;

  @override
  State<WhileInFront> createState() => _WhileInFrontState();
}

class _WhileInFrontState extends State<WhileInFront> {
  late final Timer _turns;
  bool _isInFront = true;

  /// Whether a turn has come while something else was in front.
  bool _isDue = false;

  @override
  void initState() {
    super.initState();
    _turns = Timer.periodic(widget.every, (_) => _turn());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isInFront = (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.valuesOf(context).enabled;
    if (_isInFront && _isDue) {
      // What it changes may be built right now.
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _turn() : null);
    }
  }

  void _turn() {
    _isDue = !_isInFront && widget.catchesUp;
    if (_isInFront) {
      widget.onTurn();
    }
  }

  @override
  void dispose() {
    _turns.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
