import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../scope.dart';

/// Around every page of what is not in our library. Takes the page away when this person may no longer see it.
class OutsideGate extends StatefulWidget {
  const OutsideGate({super.key, required this.child, this.openIn = const {SeerrState.on, SeerrState.signedOut}});

  final Widget child;

  /// Where the page has something for someone.
  final Set<SeerrState> openIn;

  @override
  State<OutsideGate> createState() => _OutsideGateState();
}

class _OutsideGateState extends State<OutsideGate> {
  late final void Function() _stop;

  @override
  void initState() {
    super.initState();
    final state = SessionScope.of(context).seerr.state;
    _stop = state.listen(_follow);
    // It may have closed just before someone got here.
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow(state.value));
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _follow(SeerrState state) {
    final route = mounted ? ModalRoute.of(context) : null;
    if (route == null || !route.isActive || widget.openIn.contains(state)) {
      return;
    }

    // Something else can be in front of it by now.
    route.isCurrent ? Navigator.of(context).pop() : Navigator.of(context).removeRoute(route);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
