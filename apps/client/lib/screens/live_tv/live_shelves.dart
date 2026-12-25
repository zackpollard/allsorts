import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/kept_page.dart';
import '../../components/section_column.dart';
import '../../components/while_in_front.dart';
import '../../constants.dart';
import '../../scope.dart';
import '../shelves_view.dart';

/// Rows of programmes or recordings. They load again when what is recorded changes, and when something in them
/// is over.
class LiveShelves extends StatefulWidget {
  const LiveShelves({
    super.key,
    required this.list,
    required this.emptyMessage,
    required this.focusNode,
    this.above = const [],
    this.renewAbove,
  });

  final List<Shelf> Function(LiveTv liveTv) list;
  final String emptyMessage;
  final FocusNode focusNode;

  /// See [ShelvesView.above].
  final List<Section> above;

  /// See [ShelvesView.renewAbove].
  final Future<void> Function()? renewAbove;

  @override
  State<LiveShelves> createState() => _LiveShelvesState();
}

class _LiveShelvesState extends State<LiveShelves> {
  late final Session _session = SessionScope.of(context);
  final _shelves = Shelves();
  late final List<void Function()> _stops;

  @override
  void initState() {
    super.initState();
    final (:liveTv, :library) = (liveTv: _session.liveTv, library: _session.library);
    _shelves.show(widget.list(liveTv));
    _stops = [
      liveTv.revision.listen((_) => _note(const LibraryChange.anything())),
      library.revision.listen((_) => _note(library.change)),
    ];
  }

  void _note(LibraryChange change) {
    _shelves.note(change);
    KeptPage.whenShown(context, _shelves.catchUp);
  }

  void _renew() => unawaited(_shelves.renewProgrammes(_session.liveTv.now()));

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _shelves.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WhileInFront(
    every: programmeTick,
    catchesUp: true,
    onTurn: () => KeptPage.whenShown(context, _renew),
    child: ShelvesView(
      shelves: _shelves,
      emptyMessage: widget.emptyMessage,
      focusNode: widget.focusNode,
      above: widget.above,
      renewAbove: widget.renewAbove,
    ),
  );
}
