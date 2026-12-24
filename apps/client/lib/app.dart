import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'components/edges.dart';
import 'components/hdr_shade.dart';
import 'components/keyboard_room.dart';
import 'components/observe.dart';
import 'components/screensaver_host.dart';
import 'components/session_host.dart';
import 'components/sight_listener.dart';
import 'components/toasts.dart';
import 'components/way_back.dart';
import 'components/zoom_host.dart';
import 'constants.dart';
import 'dev/timing.dart';
import 'i18n.dart';
import 'input/front_screen.dart';
import 'input/menus.dart';
import 'input/mouse.dart';
import 'input/scrolling.dart';
import 'input/shortcuts.dart';
import 'platform/platform.dart';
import 'scope.dart';
import 'screens/connect_screen.dart';
import 'screens/exit_dialog.dart';
import 'screens/home_shell.dart';
import 'screens/people_screen.dart';
import 'screens/screen_corner.dart';
import 'screens/remote/remote_host.dart';
import 'theme.dart';

final rootBoundary = GlobalKey();

class ClientApp extends StatefulWidget {
  const ClientApp({super.key, required this.services});

  final Services services;

  @override
  State<ClientApp> createState() => _ClientAppState();
}

class _ClientAppState extends State<ClientApp> with WidgetsBindingObserver {
  late final List<void Function()> _stops;
  late final AppLifecycleListener _exit;
  late final SightListener _sight;
  void Function()? _stopReading;
  late LanguageTag _language;
  late Observable<int> _zoom;
  late Observable<Typeface> _typeface;
  late Session? _session;
  late GlobalKey<NavigatorState> _navigator;

  @override
  void initState() {
    super.initState();
    _enter();
    final accounts = widget.services.accounts;
    _stops = [accounts.active.listen((_) => unawaited(_changePerson())), reading.listen(_onReading)];
    _exit = AppLifecycleListener(onExitRequested: _onExitRequested);
    _sight = SightListener(
      widget.services.platform,
      onHide: _onHide,
      onShow: () => accounts
        ..lookAround()
        ..comeBack(Absence.outOfSight),
    );
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _exit.dispose();
    _sight.dispose();
    for (final stop in _stops) {
      stop();
    }
    _stopReading?.call();
    super.dispose();
  }

  /// Behind another window it still counts as in sight.
  void _onHide() {
    if (widget.services.platform.whileHidden != WhileHidden.everything) {
      widget.services.accounts.leave(Absence.outOfSight);
    }
  }

  Future<void> _changePerson() async {
    final account = widget.services.accounts.active.value;
    if (account == null) {
      // What was on screen may not be for whoever is there now.
      setState(_enter);
    }
    await loadStrings(widget.services.readingOf(account));
    // Someone else may have been chosen meanwhile.
    if (mounted && account != null && account == widget.services.accounts.active.value) {
      setState(_enter);
    }
  }

  /// Texts are part of the screens, so another language starts them over. What plays goes on.
  void _onReading(Reading now) {
    if (now.language != _language) {
      setState(() {
        _language = now.language;
        _navigator = GlobalKey();
      });
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) => unawaited(loadStrings(_session?.preferences.reading));

  /// Another person starts with a fresh stack of screens.
  void _enter() {
    _stopReading?.call();
    final services = widget.services;
    final account = services.accounts.active.value;
    _navigator = GlobalKey();
    _language = reading.value.language;
    _session = account == null
        ? null
        : Session(account: account, client: services.clientOf(account), services: services);
    _zoom = services.zoomOf(_session);
    _typeface = _session?.preferences.typeface ?? Observable(Typeface.ordinary);
    final wishes = _session?.preferences.reading;
    _stopReading = wishes?.listen(() => unawaited(loadStrings(wishes)));
    unawaited(_session?.loadProfile());
  }

  /// Someone closed the window. Nobody is asked, but the server still hears where they stopped.
  Future<AppExitResponse> _onExitRequested() async {
    await widget.services.leave(_session);
    return AppExitResponse.exit;
  }

  /// The Back key. Screens that want it for themselves use [PopScope].
  @override
  Future<bool> didPopRoute() async {
    if (widget.services.noticePress(_session)) {
      return true;
    }

    final navigator = _navigator.currentState!;
    if (!await navigator.maybePop() && navigator.mounted) {
      unawaited(leaveApp(navigator.context));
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
            behavior: ListBehavior(hasBars: widget.services.platform.isAtDesk),
            child: Directionality(
              textDirection: _language.isRightToLeft ? TextDirection.rtl : TextDirection.ltr,
              child: HdrShade(
                session: session,
                child: Observe(
                  _typeface,
                  builder: (context, typeface) => TypefaceScope(
                    typeface: typeface,
                    child: ZoomHost(
                      level: _zoom,
                      child: ToastHost(
                        toasts: widget.services.toasts,
                        child: ScreensaverHost(
                          session: session,
                          // Inside, because what ends the screensaver does nothing else.
                          child: MouseHost(
                            mouse: widget.services.mouse,
                            child: ShortcutHost(
                              services: widget.services,
                              session: session,
                              navigator: _navigator,
                              child: _withMenus(
                                session == null
                                    ? _navigate(
                                        widget.services.accounts.all.value.isEmpty
                                            ? const ConnectScreen()
                                            : const PeopleScreen(),
                                      )
                                    : SessionScope(
                                        session: session,
                                        child: SessionHost(
                                          key: ObjectKey(session),
                                          navigator: _navigator,
                                          child: RemoteHost(navigator: _navigator, child: _navigate(const HomeShell())),
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _withMenus(Widget child) => switch (widget.services.platform.menus) {
    final AppMenus menus => MenuHost(menus: menus, session: _session, navigator: _navigator, child: child),
    null => child,
  };

  Widget _navigate(Widget first) => FrontScreen(
    navigator: _navigator,
    child: KeyboardRoom(
      child: Navigator(
        key: _navigator,
        observers: [
          if (devBridgeUrl.isNotEmpty) PageObserver(),
          if (widget.services.mouse case final Mouse mouse) MousePages(mouse),
        ],
        onGenerateRoute: (_) => screenRoute<void>(first, hasPerson: false),
      ),
    ),
  );
}

/// Screens fade into each other. Sliding whole screens is too much for older TVs.
///
/// Every screen has a corner with what music is playing and who is watching, except those that fill the screen with
/// something else. The person is left out where they are elsewhere on the screen, or where someone is busy typing.
Route<T> screenRoute<T>(Widget screen, {bool hasCorner = true, bool hasPerson = true}) => PageRouteBuilder(
  transitionDuration: routeDuration,
  reverseTransitionDuration: routeDuration,
  transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
  pageBuilder: (_, _, _) => hasCorner
      ? WithinEdges(
          child: WithWayBack(
            child: ScreenCorner(hasPerson: hasPerson, child: screen),
          ),
        )
      : WithWayBack(isPassing: true, child: screen),
);
