import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';

/// Builds what says how far another device is: with all that the server tells about it, and once a second in between,
/// because it goes on by itself.
class RemoteClock extends StatefulWidget {
  const RemoteClock({super.key, required this.remote, required this.builder});

  final RemotePlayer remote;
  final WidgetBuilder builder;

  @override
  State<RemoteClock> createState() => _RemoteClockState();
}

class _RemoteClockState extends State<RemoteClock> {
  static const _second = Duration(seconds: 1);

  Timer? _tick;

  /// A page behind another one stands still.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tick?.cancel();
    _tick = TickerMode.valuesOf(context).enabled
        ? Timer.periodic(_second, (_) => widget.remote.isPlaying ? setState(() {}) : null)
        : null;
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Observe(widget.remote.session, builder: (context, _) => widget.builder(context));
}
