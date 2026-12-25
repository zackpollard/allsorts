import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/load_view.dart';
import '../../components/while_in_front.dart';
import '../../constants.dart';
import '../../scope.dart';

/// Loads a list about live TV, and again when what is recorded changes, when the library does, and every few
/// minutes, because programmes end by themselves.
class LiveTvLoad<T> extends StatefulWidget {
  const LiveTvLoad({super.key, required this.load, required this.builder, this.focusNode});

  final Future<T> Function(LiveTv liveTv) load;
  final Widget Function(BuildContext context, T data) builder;

  /// Where focus goes when loading fails.
  final FocusNode? focusNode;

  @override
  State<LiveTvLoad<T>> createState() => _LiveTvLoadState<T>();
}

class _LiveTvLoadState<T> extends State<LiveTvLoad<T>> {
  late final Session _session = SessionScope.of(context);
  final _reload = Observable(0);
  late final List<void Function()> _stops;

  @override
  void initState() {
    super.initState();
    _stops = [_session.liveTv.revision.listen(_again), _session.library.revision.listen(_again)];
  }

  void _again(Object? _) => _reload.value++;

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WhileInFront(
    every: liveTvRefresh,
    catchesUp: true,
    onTurn: () => _again(null),
    child: LoadView(
      load: () => widget.load(_session.liveTv),
      reloadOn: _reload,
      focusNode: widget.focusNode,
      builder: widget.builder,
    ),
  );
}
