import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/kept_page.dart';
import '../components/load_view.dart';
import '../scope.dart';
import 'shelves_view.dart';

/// Rows that have to be asked for first, such as those for each genre. Follows changes in the library.
class ShelvesPage extends StatefulWidget {
  const ShelvesPage({super.key, required this.load, this.focusNode, this.emptyMessage, this.isLazy = false});

  final Future<List<Shelf>> Function() load;
  final FocusNode? focusNode;
  final String? emptyMessage;

  /// See [ShelvesView.isLazy].
  final bool isLazy;

  @override
  State<ShelvesPage> createState() => _ShelvesPageState();
}

class _ShelvesPageState extends State<ShelvesPage> {
  late final Library _library = SessionScope.of(context).library;
  late final void Function() _stop;
  final _shelves = Shelves();

  @override
  void initState() {
    super.initState();
    _stop = _library.revision.listen((_) {
      _shelves.note(_library.change);
      KeptPage.whenShown(context, _shelves.catchUp);
    });
  }

  @override
  void dispose() {
    _stop();
    _shelves.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final shelves = await widget.load();
    if (mounted) {
      _shelves.show(shelves);
    }
  }

  @override
  Widget build(BuildContext context) => LoadView(
    focusNode: widget.focusNode,
    load: _load,
    builder: (context, _) => ShelvesView(
      shelves: _shelves,
      focusNode: widget.focusNode,
      isLazy: widget.isLazy,
      emptyMessage: widget.emptyMessage,
    ),
  );
}
