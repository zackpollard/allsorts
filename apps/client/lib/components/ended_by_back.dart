import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

/// Has Back end what was begun on a page, before it leaves that.
class EndedByBack extends StatefulWidget {
  const EndedByBack({super.key, required this.isBegun, required this.onEnd, required this.child});

  final bool isBegun;
  final VoidCallback onEnd;
  final Widget child;

  @override
  State<EndedByBack> createState() => _EndedByBackState();
}

class _EndedByBackState extends State<EndedByBack> {
  Observable<VoidCallback?>? _begun;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _begun = context.dependOnInheritedWidgetOfExactType<PlaceBack>()?.begun;
    _tellPlace();
  }

  @override
  void didUpdateWidget(EndedByBack old) {
    super.didUpdateWidget(old);
    _tellPlace();
  }

  @override
  void dispose() {
    _setBegun(isBegun: false);
    super.dispose();
  }

  void _end() => widget.onEnd();

  void _tellPlace() => _setBegun(isBegun: widget.isBegun);

  /// After this frame, because the page around it asks for it while it is built.
  void _setBegun({required bool isBegun}) {
    final begun = _begun;
    if (begun == null || isBegun == (begun.value == _end)) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isBegun && mounted) {
        begun.value = _end;
      } else if (begun.value == _end) {
        begun.value = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) => _begun == null
      ? PopScope(
          canPop: !widget.isBegun,
          onPopInvokedWithResult: (didPop, _) => didPop ? null : widget.onEnd(),
          child: widget.child,
        )
      : widget.child;
}

/// One of several pages that share a route, and so its Back. Whoever shows them asks [begun] first, of the one that is in
/// front.
class PlaceBack extends InheritedWidget {
  const PlaceBack({super.key, required this.begun, required super.child});

  /// Ends what was begun on this page. The value is null while nothing is.
  final Observable<VoidCallback?> begun;

  @override
  bool updateShouldNotify(PlaceBack old) => begun != old.begun;
}
