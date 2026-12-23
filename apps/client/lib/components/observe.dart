import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Rebuilds when an [Observable] changes.
class Observe<T> extends StatefulWidget {
  const Observe(this.observable, {super.key, required this.builder});

  final Observable<T> observable;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<Observe<T>> createState() => _ObserveState<T>();
}

class _ObserveState<T> extends State<Observe<T>> {
  late void Function() _stop;

  @override
  void initState() {
    super.initState();
    _stop = _listen();
  }

  void Function() _listen() => widget.observable.listen((_) => setState(() {}));

  @override
  void didUpdateWidget(Observe<T> old) {
    super.didUpdateWidget(old);
    if (old.observable != widget.observable) {
      _stop();
      _stop = _listen();
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.observable.value);
}

/// Rebuilds when any of several values changes.
class ObserveAll extends StatefulWidget {
  const ObserveAll(this.observables, {super.key, required this.builder});

  final List<Observable<Object?>> observables;
  final WidgetBuilder builder;

  @override
  State<ObserveAll> createState() => _ObserveAllState();
}

class _ObserveAllState extends State<ObserveAll> {
  late List<void Function()> _stops;

  @override
  void initState() {
    super.initState();
    _stops = _listen();
  }

  List<void Function()> _listen() => [
    for (final observable in widget.observables) observable.listen((_) => setState(() {})),
  ];

  void _stop() {
    for (final stop in _stops) {
      stop();
    }
  }

  @override
  void didUpdateWidget(ObserveAll old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.observables, widget.observables)) {
      _stop();
      _stops = _listen();
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
