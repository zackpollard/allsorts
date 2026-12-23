import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../scope.dart';

/// Has the player ready for [item] once someone has stayed on this page for a moment.
class PreparedStart extends StatefulWidget {
  const PreparedStart({super.key, required this.item, required this.from, required this.tracks, required this.child});

  /// What the button to play starts. Null when there is none.
  final BaseItemDto? item;
  final Duration from;
  final TrackChoice tracks;
  final Widget child;

  @override
  State<PreparedStart> createState() => _PreparedStartState();
}

class _PreparedStartState extends State<PreparedStart> {
  Timer? _rest;

  /// Screens stop their animations while another one covers them, so this also comes when someone returns.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _begin();
  }

  @override
  void didUpdateWidget(PreparedStart old) {
    super.didUpdateWidget(old);
    _begin();
  }

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  void _begin() {
    _rest?.cancel();
    if (TickerMode.valuesOf(context).enabled) {
      _rest = Timer(restDelay, _prepare);
    }
  }

  void _prepare() {
    if (widget.item case final BaseItemDto item) {
      unawaited(SessionScope.of(context).player.prepare(item, from: widget.from, tracks: widget.tracks));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
