import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/clock.dart';
import '../components/highlight.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/quiet_panel.dart';
import '../components/room.dart';
import '../components/tabbed_view.dart';
import '../components/under_top.dart';
import '../components/while_in_front.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../platform/platform.dart';
import '../scope.dart';
import '../theme.dart';
import 'exit_dialog.dart';
import 'find_server.dart';
import 'favorites_view.dart';
import 'home_view.dart';
import 'new_version/new_version_host.dart';
import 'open_item.dart';
import 'people_screen.dart';
import 'remote/control_screen.dart';
import 'remote/group_panel.dart';
import 'requests/discover_view.dart';
import 'screen_corner.dart';
import 'search_view.dart';
import 'settings/settings_view.dart';
import 'unnoted.dart';

/// The first screen after signing in: navigation above, the chosen part below.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: LoadView(
      load: SessionScope.of(context).home.loadViews,
      reloadOn: SessionScope.of(context).home.viewsRevision,
      isPulled: false,
      placeholder: switch (SessionScope.of(context).home.keptViews) {
        final List<BaseItemDto> views => _Tabs(views: views, areKept: true),
        null => null,
      },
      builder: (context, views) => _Tabs(views: views),
      onFailure: (context, error, retry) => ErrorPanel.of(
        error,
        // The server refuses everything outside the hours someone may use it.
        message: error is RequestRejected && error.statusCode == 403 ? t('error_refused') : null,
        onRetry: retry,
        otherActions: [
          // A server that knows nobody here may be another one at the old address.
          if (error is ServerUnreachable || (error is RequestRejected && error.isUnauthorized))
            RowAction(
              label: t('server_find'),
              icon: AppIcons.search,
              onSelect: () => unawaited(_findServer(context, retry)),
            ),
          RowAction(
            label: t('switch_person'),
            icon: AppIcons.switchPerson,
            onSelect: () => unawaited(openPersonMenu(context)),
          ),
        ],
      ),
    ),
  );

  Future<void> _findServer(BuildContext context, VoidCallback retry) async {
    final account = SessionScope.of(context).account;
    final server = await findServer(context, account);
    if (server == null || !context.mounted) {
      return;
    }

    if (server.id != account.serverId) {
      return openSignIn(context, server);
    }

    retry();
  }
}

class _Tab {
  const _Tab({required this.id, required this.label, required this.builder, this.icon, this.count = 0});

  final String id;
  final String label;
  final IconData? icon;

  /// How much waits there for this person.
  final int count;
  final Widget Function(FocusNode node) builder;
}

class _Tabs extends StatefulWidget {
  const _Tabs({required this.views, this.areKept = false});

  final List<BaseItemDto> views;

  /// Whether they are those from last time. What is in them waits until the server has named them again, because it
  /// also answers people who may no longer see it.
  final bool areKept;

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  /// Where you start.
  static const _homeId = 'home';
  static const _discoverId = 'discover';

  final _navigation = FocusNode();
  final _content = PageNode();
  late List<_Tab> _tabs = _newTabs();
  late int _index = _homeIndex;
  late int _highlighted = _index;
  Timer? _change;
  late final StreamSubscription<Place> _places;
  late final Session _session = SessionScope.of(context);
  late final ClientPlatform _platform = ServicesScope.of(context).platform;

  /// Whether the open tab has scrolled, which is only known where people are near.
  final _isScrolled = ValueNotifier(false);
  final _scroll = GlobalKey<UnderTopState>();
  late final List<void Function()> _stops;

  int get _homeIndex => _indexOf(_homeId);

  int _indexOf(String id) => _tabs.indexWhere((tab) => tab.id == id);

  List<_Tab> _newTabs() => [
    _Tab(
      id: 'search',
      label: t('search'),
      icon: AppIcons.search,
      builder: (node) => SearchView(focusNode: node),
    ),
    _Tab(
      id: _homeId,
      label: t('home'),
      builder: (node) => HomeView(focusNode: node),
    ),
    for (final view in widget.views)
      _Tab(
        id: view.id!,
        label: view.name ?? '',
        builder: (node) => widget.areKept ? LoadingPanel(focusNode: node) : tabFor(view, node),
      ),
    // It also stays while the service is away, because one that comes and goes would move the others.
    if (SeerrState.connected.contains(_session.seerr.state.value))
      _Tab(
        id: _discoverId,
        label: t('discover'),
        count: _session.requests.waiting.value,
        builder: (node) => DiscoverView(focusNode: node),
      ),
    _Tab(
      id: 'favorites',
      label: t('favorites'),
      icon: AppIcons.favorite,
      builder: (node) => FavoritesView(focusNode: node),
    ),
    _Tab(
      id: 'settings',
      label: t('settings'),
      icon: AppIcons.settings,
      builder: (node) => SettingsView(focusNode: node),
    ),
  ];

  @override
  void didUpdateWidget(_Tabs old) {
    super.didUpdateWidget(old);
    _renewTabs();
  }

  /// Tabs can appear, move and disappear. The open one stays open for as long as it is there. After it comes the one
  /// someone is about to open.
  void _renewTabs() {
    final (open, old) = (_tabs[_index].id, _tabs);
    _tabs = _newTabs();
    final hadFocus = _content.hasFocus;
    final index = _indexOf(open);
    _highlighted = index < 0 && _highlighted == _index
        ? _homeIndex
        : followHighlight(_highlighted, from: [for (final tab in old) tab.id], to: [for (final tab in _tabs) tab.id]);
    _index = index < 0 ? _highlighted : index;
    if (index < 0 && hadFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _content.requestFocus());
    }
  }

  @override
  void initState() {
    super.initState();
    _stops = [
      _session.syncPlay.group.listen((_) => setState(() {})),
      _session.devices.current.listen((_) => setState(() {})),
      _session.requests.waiting.listen((_) => setState(_renewTabs)),
      _session.seerr.state.listen((_) {
        setState(_renewTabs);
        _countWaiting();
      }),
    ];
    _countWaiting();
    _places = _session.places.stream.listen((place) {
      _open(switch (place) {
        Place.search => 0,
        Place.home => _homeIndex,
        Place.discover => _indexOf(_discoverId),
        Place.settings => _tabs.length - 1,
      });
      if (place == Place.home) {
        _scroll.currentState?.goToTop();
      }
    });
  }

  void _countWaiting() => unawaited(_session.requests.countWaiting());

  @override
  void dispose() {
    unawaited(_places.cancel());
    for (final stop in _stops) {
      stop();
    }
    _change?.cancel();
    _isScrolled.dispose();
    _navigation.dispose();
    _content.dispose();
    super.dispose();
  }

  /// Waits for the highlight to rest, so passing over a library does not load it.
  void _onHighlight(int button) {
    _change?.cancel();
    final index = button - _menus.length;
    if (index < 0) {
      _highlighted = _index;
      return;
    }

    _highlighted = index;
    _change = Timer(backdropDelay, () => _show(_highlighted));
  }

  /// The page that is open already is left alone, because building it again takes a while.
  void _show(int index) {
    if (index != _index) {
      setState(() => _index = index);
    }
  }

  /// These stand before the tabs, and open a menu instead of a page.
  List<RowAction> get _menus => [
    RowAction(
      label: t('switch_person'),
      picture: const OwnAvatar(size: 30),
      isIconOnly: true,
      onSelect: () => unawaited(openPersonMenu(context)),
    ),
    if (_session.syncPlay.group.value != null)
      RowAction(
        label: t('watch_together'),
        icon: AppIcons.group,
        isIconOnly: true,
        onSelect: () => unawaited(openGroups(context)),
      ),
    if (_session.devices.current.value case final RemotePlayer remote)
      RowAction(
        label: remote.name,
        icon: AppIcons.cast,
        isIconOnly: true,
        onSelect: () => openControls(Navigator.of(context)),
      ),
  ];

  /// Goes to the content, or only to the [isTop] of the page. Nowhere for a tab that is not there.
  void _open(int index, {bool isTop = false}) {
    if (index < 0) {
      return;
    }

    _change?.cancel();
    _highlighted = index;
    _show(index);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => (isTop ? _content.top : _content).requestFocus())
      // Nothing may have changed that is drawn.
      ..ensureVisualUpdate();
  }

  bool _onContentPress(RemotePress press) {
    if (press.key != RemoteKey.up) {
      return false;
    }

    _navigation.requestFocus();
    return true;
  }

  /// Whether Back leads out of the app without a word, once there is nothing left to go back to.
  bool get _isLeftByBack => _platform.backAtStart == BackAtStart.hides;

  void _onBack() {
    // With the mouse or a finger nobody goes to the bar for another page.
    final hasKeys = (Hands.of(context)?.inUse.value ?? Hand.keys) == Hand.keys;
    if (!_navigation.hasFocus && hasKeys) {
      _navigation.requestFocus();
    } else if (_index != _homeIndex) {
      _open(_homeIndex);
    } else if (_isLeftByBack && _isScrolled.value) {
      _scroll.currentState!.goToTop();
    } else {
      unawaited(leaveApp(context));
    }
  }

  Widget _follow(Widget tab) => _platform.isNear
      ? UnderTop(
          key: _scroll,
          top: 0,
          height: double.infinity,
          onChange: (isScrolled) => _isScrolled.value = isScrolled,
          child: tab,
        )
      : tab;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _isScrolled,
    builder: (context, isScrolled, child) => PopScope(
      // The system shows beforehand where this leads, so it has to know.
      canPop: _isLeftByBack && _index == _homeIndex && !isScrolled,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : _onBack(),
      child: child!,
    ),
    child: WhileInFront(
      every: waitingLife,
      onTurn: _countWaiting,
      child: NewVersionHost(
        isFree: !widget.areKept && _index == _homeIndex,
        child: Stack(
          children: [
            Positioned.fill(
              child: RemoteArea(
                canFocus: false,
                onPress: _onContentPress,
                child: _follow(KeyedSubtree(key: ValueKey(_tabs[_index].id), child: _tabs[_index].builder(_content))),
              ),
            ),
            PositionedDirectional(
              top: Room.of(context).barTop,
              start: Room.marginsOf(context, inset: 20).start,
              end: Room.marginsOf(context, inset: 20).end,
              child: Row(
                children: [
                  // Long rows of libraries end at the clock instead of running under it.
                  Expanded(
                    child: RemoteArea(
                      canFocus: false,
                      // Whoever holds the key to get to the end of the row wants to stop there.
                      onPress: (press) =>
                          press.key == RemoteKey.right && !press.isRepeat && ScreenCorner.enter(context),
                      child: ButtonRow(
                        focusNode: _navigation,
                        isQuiet: true,
                        isOpenEnded: true,
                        pinned: _menus.length,
                        onHighlight: _onHighlight,
                        onPress: (press) {
                          if (press.key == RemoteKey.down) {
                            _open(_highlighted, isTop: true);
                          }
                          return press.key == RemoteKey.down;
                        },
                        actions: [
                          ..._menus,
                          for (final (index, tab) in _tabs.indexed)
                            RowAction(
                              id: tab.id,
                              label: tab.label,
                              icon: tab.icon,
                              count: tab.count,
                              isIconOnly: tab.icon != null,
                              isOn: index == _index,
                              onSelect: () => _open(index),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const UnnotedSign(padding: EdgeInsetsDirectional.only(start: 20)),
                  Observe(
                    SessionScope.of(context).preferences.hasClock,
                    // A narrow page has no room for it beside the places.
                    builder: (context, isShown) => isShown && !Room.of(context).isNarrow
                        ? const Padding(padding: EdgeInsetsDirectional.only(start: 20, end: 20), child: Clock())
                        : const SizedBox.shrink(),
                  ),
                  const CornerSpace.beside(),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
