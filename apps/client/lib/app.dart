import 'dart:async';

import 'package:flutter/widgets.dart';

import 'components/session_host.dart';
import 'components/tv_canvas.dart';
import 'constants.dart';
import 'scope.dart';
import 'screens/connect_screen.dart';
import 'screens/home_shell.dart';
import 'screens/people_screen.dart';
import 'theme.dart';

final rootBoundary = GlobalKey();

class ClientApp extends StatefulWidget {
  const ClientApp({super.key, required this.services});

  final Services services;

  @override
  State<ClientApp> createState() => _ClientAppState();
}

class _ClientAppState extends State<ClientApp> with WidgetsBindingObserver {
  late final void Function() _stop;
  late Session? _session;
  late GlobalKey<NavigatorState> _navigator;

  @override
  void initState() {
    super.initState();
    _enter();
    _stop = widget.services.accounts.active.listen((_) => setState(_enter));
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  /// Another person starts with a fresh stack of screens.
  void _enter() {
    final services = widget.services;
    final account = services.accounts.active.value;
    _navigator = GlobalKey();
    _session = account == null
        ? null
        : Session(
            account: account,
            client: services.createClient(account.baseUrl, token: account.token),
            services: services,
          );
    unawaited(_session?.refreshAccount());
  }

  /// The Back key. Screens that want it for themselves use [PopScope].
  @override
  Future<bool> didPopRoute() async {
    if (!await _navigator.currentState!.maybePop()) {
      unawaited(widget.services.platform.exit());
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return ServicesScope(
      services: widget.services,
      child: WidgetsApp(
        title: appName,
        color: Palette.background,
        textStyle: TextStyles.body,
        debugShowCheckedModeBanner: false,
        // Focus moves only where our own areas say.
        shortcuts: const {},
        builder: (context, _) => RepaintBoundary(
          key: rootBoundary,
          child: ScrollConfiguration(
            // Scrollbars are for mice.
            behavior: const ScrollBehavior().copyWith(scrollbars: false),
            child: TvCanvas(
              child: session == null
                  ? _navigate(widget.services.accounts.all.value.isEmpty ? const ConnectScreen() : const PeopleScreen())
                  : SessionScope(
                      session: session,
                      child: SessionHost(
                        key: ObjectKey(session),
                        navigator: _navigator,
                        child: _navigate(const HomeShell()),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _navigate(Widget first) => Navigator(key: _navigator, onGenerateRoute: (_) => screenRoute<void>(first));
}

/// Screens fade into each other. Sliding whole screens is too much for older TVs.
Route<T> screenRoute<T>(Widget screen) => PageRouteBuilder(
  transitionDuration: routeDuration,
  reverseTransitionDuration: routeDuration,
  transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
  pageBuilder: (_, _, _) => screen,
);
