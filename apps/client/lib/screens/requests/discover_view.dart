import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/load_view.dart';
import '../../components/room.dart';
import '../../components/shelves_with_heading.dart';
import '../../i18n.dart';
import '../../input/hands.dart';
import '../../scope.dart';
import '../settings/requests_page.dart';
import '../shelves_view.dart';

/// What there is beyond the library: what waits for approval, what someone asked for, and the rows that whoever runs the
/// server set up.
class DiscoverView extends StatefulWidget {
  const DiscoverView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  State<DiscoverView> createState() => _DiscoverViewState();
}

class _DiscoverViewState extends State<DiscoverView> {
  late final Session _session = SessionScope.of(context);
  final _reload = Observable(0);
  late final void Function() _stop;

  @override
  void initState() {
    super.initState();
    // Someone who was signed out is back.
    _stop = _session.seerr.state.listen((state) => state == SeerrState.on ? _reload.value++ : null);
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LoadView(
    load: _session.discover.load,
    reloadOn: _reload,
    focusNode: widget.focusNode,
    onFailure: (context, error, retry) => explainOutside(context, error, retry, focusNode: widget.focusNode),
    builder: (context, _) => Hands.canTouch(context) || Room.of(context).isTight
        ? Padding(
            padding: EdgeInsets.only(top: Room.of(context).headTop),
            child: ShelvesView(
              shelves: _session.discover.shelves,
              focusNode: widget.focusNode,
              emptyMessage: t('discover_empty'),
            ),
          )
        : ShelvesWithHeading(
            shelves: _session.discover.shelves,
            focusNode: widget.focusNode,
            emptyMessage: t('discover_empty'),
          ),
  );
}
