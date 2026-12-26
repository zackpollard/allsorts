import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'components/edges.dart';
import 'components/hdr_shade.dart';
import 'components/keyboard_room.dart';
import 'components/observe.dart';
import 'components/page_change.dart';
import 'components/parked_gate.dart';
import 'components/pull_back.dart';
import 'components/screensaver_host.dart';
import 'components/session_host.dart';
import 'components/toasts.dart';
import 'components/way_back.dart';
import 'components/zoom_host.dart';
import 'constants.dart';
import 'dev/timing.dart';
import 'i18n.dart';
import 'input/front_screen.dart';
import 'input/hands.dart';
import 'input/menus.dart';
import 'input/scrolling.dart';
import 'input/shortcuts.dart';
import 'platform/platform.dart';
import 'running.dart';
import 'scope.dart';
import 'screens/connect_screen.dart';
import 'screens/exit_dialog.dart';
import 'screens/guest_host.dart';
import 'screens/home_shell.dart';
import 'screens/music/music_strip.dart';
import 'screens/people_screen.dart';
import 'screens/screen_corner.dart';
import 'screens/remote/remote_host.dart';
import 'theme.dart';

final rootBoundary = GlobalKey();

class ClientApp extends StatefulWidget {
  const ClientApp({super.key, required this.running});

  final Running running;

  @override
  State<ClientApp> createState() => _ClientAppState();
}

class _ClientAppState extends State<ClientApp> with WidgetsBindingObserver {
  late final Services _services = widget.running.services;
  late final List<void Function()> _stops;
  late LanguageTag _language;
  late Observable<int> _zoom;
  late Observable<Typeface> _typeface;
  late Session? _session;
  late GlobalKey<NavigatorState> _navigator;

  @override
  void initState() {
    super.initState();
    _enter();
    _stops = [
      widget.running.session.listen((_) => setState(_enter)),
      _services.accounts.question.listen((_) => _findSession() == _session ? null : setState(_enter)),
      reading.listen(_onReading),
    ];
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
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

  /// Null while nobody may see anything of whoever is watching, or was a moment ago.
  Session? _findSession() {
    final session = widget.running.session.value;
    final isHidden = _services.accounts.question.value != null || (session?.isOver ?? false);
    return isHidden ? null : session;
  }

  /// Another person starts with a fresh stack of screens.
  void _enter() {
    final session = _session = _findSession();
    _navigator = GlobalKey();
    _language = reading.value.language;
    _zoom = _services.zoomOf(session);
    _typeface = session?.preferences.typeface ?? Observable(Typeface.ordinary);
  }

  /// The Back key. Screens that want it for themselves use [PopScope].
  @override
  Future<bool> didPopRoute() async {
    if (_services.noticePress(_session)) {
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
      services: _services,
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
            behavior: ListBehavior(hands: _services.platform.isNear ? _services.hands : null),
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
                      child: _whenParked(
                        ToastHost(
                          toasts: _services.toasts,
                          child: ScreensaverHost(
                            session: session,
                            // Inside, because what ends the screensaver does nothing else.
                            child: HandsHost(
                              hands: _services.hands,
                              child: ShortcutHost(
                                services: _services,
                                session: session,
                                navigator: _navigator,
                                child: _withMenus(
                                  session == null
                                      ? _navigate(
                                          _services.accounts.all.value.isEmpty
                                              ? const ConnectScreen()
                                              : const PeopleScreen(),
                                        )
                                      : SessionScope(
                                          session: session,
                                          child: SessionHost(
                                            key: ObjectKey(session),
                                            navigator: _navigator,
                                            child: RemoteHost(
                                              navigator: _navigator,
                                              child: _navigate(const HomeShell()),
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
        ),
      ),
    );
  }

  Widget _whenParked(Widget child) => switch (_services.platform.car) {
    final Car car => ParkedGate(car: car.state, child: child),
    null => child,
  };

  Widget _withMenus(Widget child) => switch (_services.platform.menus) {
    final AppMenus menus => MenuHost(menus: menus, session: _session, navigator: _navigator, child: child),
    null => child,
  };

  Widget _navigate(Widget first) => FrontScreen(
    navigator: _navigator,
    child: _withGuests(
      KeyboardRoom(
        child: PullBack(
          navigator: _navigator,
          child: Navigator(
            key: _navigator,
            observers: [
              if (devBridgeUrl.isNotEmpty) PageObserver(),
              if (_services.hands case final Hands hands) HandsOnPages(hands),
            ],
            // What the first page has at its lower edge, it puts there itself.
            onGenerateRoute: (_) => screenRoute<void>(first, hasPerson: false, hasStrip: false),
          ),
        ),
      ),
    ),
  );

  Widget _withGuests(Widget child) =>
      _services.platform.links == null ? child : GuestHost(navigator: _navigator, child: child);
}

/// Every screen has a corner with who is watching, and the music that plays there or at its lower edge, except those that
/// fill the screen with something else. The person is left out where they are elsewhere on the screen, or where someone is
/// busy typing, and the strip with the music by a page that has its own.
///
/// Where it comes from is [way]. Without one, what fills the screen stays where it is. It has the way back at its corner,
/// unless it says itself when that [hasArrow]. All of it follows the language, unless it has a [direction] of its own.
Route<T> screenRoute<T>(
  Widget screen, {
  bool hasCorner = true,
  bool hasPerson = true,
  bool hasStrip = true,
  bool hasArrow = true,
  PageWay? way,
  TextDirection? direction,
}) {
  final page = hasCorner ? ScreenCorner(hasPerson: hasPerson, child: screen) : screen;
  final withArrow = hasArrow ? WithWayBack(isPassing: !hasCorner, isDown: way == PageWay.below, child: page) : page;
  final whole = hasCorner
      ? WithinEdges.below(child: hasStrip ? WithMusicStrip(child: withArrow) : withArrow)
      : withArrow;
  return PageChange(
    way: way ?? (hasCorner ? PageWay.side : PageWay.none),
    page: direction == null ? whole : Directionality(textDirection: direction, child: whole),
  );
}
