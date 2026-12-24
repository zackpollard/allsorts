import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/sight_listener.dart';
import '../../components/while_in_front.dart';
import '../../constants.dart';
import '../../scope.dart';
import 'new_version_panel.dart';

/// Looks for new versions and offers them, but only where that is in nobody's way: on the first page, once it has been
/// there for a while in front of somebody, with nothing playing and nobody pressing anything.
class NewVersionHost extends StatefulWidget {
  const NewVersionHost({super.key, required this.isFree, required this.child});

  /// Whether the page beneath can do without the line and without anybody's eyes.
  final bool isFree;
  final Widget child;

  @override
  State<NewVersionHost> createState() => _NewVersionHostState();
}

class _NewVersionHostState extends State<NewVersionHost> {
  late final Services _services = ServicesScope.of(context);
  late final Session _session = SessionScope.of(context);
  late final SightListener _sight;
  bool _isAsking = false;

  /// Whoever opens the app to go on with what was under way does not wait for the first turn.
  late final Timer _resumption;

  @override
  void initState() {
    super.initState();
    _sight = SightListener(_services.platform, onShow: _services.renewPress);
    _resumption = Timer(calmDelay, () {
      if (_services.versions case final NewVersions versions when versions.isUnderWay) {
        unawaited(_onTurn(versions));
      }
    });
  }

  @override
  void dispose() {
    _resumption.cancel();
    _sight.dispose();
    super.dispose();
  }

  bool get _isCalm =>
      widget.isFree &&
      _sight.isInSight &&
      (ModalRoute.isCurrentOf(context) ?? true) &&
      _session.player.isIdle &&
      !_services.idle.isIdle.value &&
      _services.sinceLastPress >= calmDelay;

  Future<void> _onTurn(NewVersions versions) async {
    if (_isAsking || !_isCalm) {
      return;
    }

    _isAsking = true;
    try {
      if (await versions.turn() && mounted && _isCalm) {
        await showNewVersion(context);
      }
    } finally {
      _isAsking = false;
    }
  }

  @override
  Widget build(BuildContext context) => switch (_services.versions) {
    final NewVersions versions => WhileInFront(
      every: calmTurn,
      onTurn: () => unawaited(_onTurn(versions)),
      child: widget.child,
    ),
    null => widget.child,
  };
}
