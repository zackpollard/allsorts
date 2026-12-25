import 'dart:async';

import 'package:flutter/widgets.dart';

import '../components/dialog.dart';
import '../i18n.dart';
import '../scope.dart';
import 'guest_sheet.dart';

/// Asks who is to be signed in on another device once the camera of the phone has opened its code in this app. That waits for
/// whoever still has to say who is watching.
class GuestHost extends StatefulWidget {
  const GuestHost({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<GuestHost> createState() => _GuestHostState();
}

class _GuestHostState extends State<GuestHost> {
  late final Services _services = ServicesScope.of(context);
  late final List<void Function()> _stops;

  @override
  void initState() {
    super.initState();
    _stops = [_services.guestRequest.listen((_) => _ask()), _services.accounts.question.listen((_) => _ask())];
    _ask();
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  /// Somebody else brings other pages, which are only there after this.
  void _ask() => WidgetsBinding.instance
    ..addPostFrameCallback((_) => mounted ? _open() : null)
    ..scheduleFrame();

  void _open() {
    final Services(:guestRequest, :accounts) = _services;
    final request = guestRequest.value;
    if (request == null || accounts.question.value != null) {
      return;
    }

    guestRequest.value = null;
    final pages = widget.navigator.currentContext!;
    final serverId = request.findServer(accounts);
    unawaited(
      serverId == null
          ? tell(pages, title: t('guests_nobody'), detail: describeStrangeServer(request))
          : letGuestsIn(pages, request, serverId: serverId),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
