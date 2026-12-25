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

/// Rebuilds only when what it picks from a value is another. For one that changes with every step of the mouse.
class ObservePart<T, P> extends StatefulWidget {
  const ObservePart(this.listenable, {super.key, required this.pick, required this.builder});

  final ValueListenable<T> listenable;
  final P Function(T value) pick;
  final Widget Function(BuildContext context, P part) builder;

  @override
  State<ObservePart<T, P>> createState() => _ObservePartState();
}

class _ObservePartState<T, P> extends State<ObservePart<T, P>> {
  late P _part = _pick();

  P _pick() => widget.pick(widget.listenable.value);

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_look);
  }

  @override
  void didUpdateWidget(ObservePart<T, P> old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable) {
      old.listenable.removeListener(_look);
      widget.listenable.addListener(_look);
    }
    _part = _pick();
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_look);
    super.dispose();
  }

  void _look() {
    final part = _pick();
    if (part != _part) {
      setState(() => _part = part);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _part);
}

/// Rebuilds only when what it reads from several values is another. For what follows a clock.
class ObserveWhat<T> extends StatefulWidget {
  const ObserveWhat(this.observables, {super.key, required this.read, required this.builder});

  final List<Observable<Object?>> observables;
  final T Function() read;
  final Widget Function(BuildContext context, T what) builder;

  @override
  State<ObserveWhat<T>> createState() => _ObserveWhatState();
}

class _ObserveWhatState<T> extends State<ObserveWhat<T>> {
  late final List<void Function()> _stops = [for (final observable in widget.observables) observable.listen(_look)];
  late T _what;

  @override
  void initState() {
    super.initState();
    _what = widget.read();
    _stops;
  }

  @override
  void didUpdateWidget(ObserveWhat<T> old) {
    super.didUpdateWidget(old);
    _what = widget.read();
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  void _look(Object? _) {
    final what = widget.read();
    if (what != _what) {
      setState(() => _what = what);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _what);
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
