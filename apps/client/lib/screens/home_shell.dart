import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/clock.dart';
import '../components/edges.dart';
import '../components/ended_by_back.dart';
import '../components/highlight.dart';
import '../components/item_card.dart';
import '../components/kept_page.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/places_bar.dart';
import '../components/pull_to_load.dart';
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
import 'downloads/here_view.dart';
import 'exit_dialog.dart';
import 'find_server.dart';
import 'favorites_view.dart';
import 'home_view.dart';
import 'libraries_view.dart';
import 'music/music_strip.dart';
import 'new_version/new_version_host.dart';
import 'open_item.dart';
import 'person_sheet.dart';
import 'remote/control_screen.dart';
import 'remote/group_panel.dart';
import 'requests/discover_view.dart';
import 'screen_corner.dart';
import 'search_view.dart';
import 'settings/settings_view.dart';
import 'under_title.dart';
import 'unnoted.dart';

/// The first screen after signing in, with all places of the app: in a line above the open one, or in a bar at the edge of
/// a small screen.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  /// Whether the places are in a bar. That has only some of them, and the way to the others.
  static bool hasBar(BuildContext context) => ServicesScope.of(context).platform.isNear && Room.of(context).isTight;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: Observe(SessionScope.of(context).isWithoutServer, builder: _build),
  );

  /// Whoever has something on this device gets to that also when the server says nothing.
  Widget _build(BuildContext context, bool isAway) {
    final Session(:home, :here) = SessionScope.of(context);
    final hasHere = here?.hasAny ?? false;
    final before = switch (home.keptViews) {
      final List<BaseItemDto> views => _Tabs(views: views, areKept: true, isAway: isAway),
      null when isAway => const _Tabs(views: [], areKept: true, isAway: true),
      null => const WithMusicStrip(child: LoadingPanel()),
    };
    return LoadView(
      load: home.loadViews,
      reloadOn: home.viewsRevision,
      isPulled: false,
      placeholder: before,
      builder: (context, views) => _Tabs(views: views),
      // Also for the moment between a server that is back and its answer.
      onFailure: (context, error, retry) =>
          error is ServerUnreachable && hasHere ? before : WithMusicStrip(child: _explain(context, error, retry)),
    );
  }

  Widget _explain(BuildContext context, Object error, VoidCallback retry) => ErrorPanel.of(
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

/// One of the places.
class _Tab {
  const _Tab({
    required this.id,
    required this.label,
    required this.builder,
    this.icon,
    this.barIcon,
    this.count = 0,
    this.hasName = true,
  });

  final String id;
  final String label;

  /// Stands in the line for the label.
  final IconData? icon;

  /// Stands in the bar above the label.
  final IconData? barIcon;

  /// How much waits there for this person.
  final int count;

  /// Whether its page needs the label above it where that does not stand in a line.
  final bool hasName;
  final Widget Function(FocusNode node) builder;
}

/// What an open place has on the screen.
class _Page {
  final node = PageNode();
  final scroll = GlobalKey<UnderTopState>();
  final _content = GlobalKey();

  /// Whether it has scrolled, which is only known where people are near.
  final isScrolled = ValueNotifier(false);

  /// Whether it has done so under the line with the places.
  final isUnderLine = ValueNotifier(false);

  /// See [PlaceBack].
  final begun = Observable<VoidCallback?>(null);
  _Tab? _tab;
  late Widget _child;

  /// The same one for as long as the place is the same, so that it is only built again when something in it changes.
  Widget contentOf(_Tab tab) {
    if (tab != _tab) {
      _tab = tab;
      _child = PlaceBack(key: _content, begun: begun, child: tab.builder(node));
    }
    return _child;
  }

  void dispose() {
    node.dispose();
    isScrolled.dispose();
    isUnderLine.dispose();
  }
}

class _Tabs extends StatefulWidget {
  const _Tabs({required this.views, this.areKept = false, this.isAway = false});

  final List<BaseItemDto> views;

  /// Whether they are those from last time. What is in them waits until the server has named them again, because it
  /// also answers people who may no longer see it.
  final bool areKept;

  /// Whether nobody names them now, because the server is out of reach.
  final bool isAway;

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  static const _searchId = 'search';

  /// Where you start.
  static const _homeId = 'home';
  static const _discoverId = 'discover';
  static const _settingsId = 'settings';

  /// Where everything else is that the bar has no room for. The line has all of that itself.
  static const _librariesId = 'libraries';

  /// What is on this device. In the bar it is one of the libraries.
  static const _hereId = 'here';

  final _navigation = FocusNode();

  /// By the place. Those in the bar stay as they were left. Of all others there is only the open one, as on a TV.
  final _pages = <String, _Page>{};
  late List<_Tab> _tabs = _newTabs();
  late int _index = _firstIndex;
  late int _highlighted = _index;
  bool _hasBar = false;

  /// Whether somebody has gone to a place themselves.
  bool _hasChosen = false;
  late bool _hasHere = _session.here?.hasAny ?? false;
  Timer? _change;
  late final StreamSubscription<Place> _places;
  late final Session _session = SessionScope.of(context);
  late final ClientPlatform _platform = ServicesScope.of(context).platform;
  late final List<void Function()> _stops;

  int get _homeIndex => _indexOf(_homeId);

  int get _firstIndex => widget.isAway ? _indexOf(_hereId) : _homeIndex;

  int _indexOf(String id) => _tabs.indexWhere((tab) => tab.id == id);

  _Page get _page => _pageOf(_tabs[_index]);

  _Page _pageOf(_Tab tab) => _pages.putIfAbsent(tab.id, _Page.new);

  /// With the mouse or a finger nobody goes to the places for another page, or to the page from there.
  bool get _hasKeys => (Hands.of(context)?.inUse.value ?? Hand.keys) == Hand.keys;

  List<_Tab> _newTabs() => [
    _Tab(
      id: _searchId,
      label: t('search'),
      icon: AppIcons.search,
      barIcon: AppIcons.search,
      hasName: false,
      builder: (node) => SearchView(focusNode: node),
    ),
    _Tab(
      id: _homeId,
      label: t('home'),
      barIcon: AppIcons.home,
      hasName: false,
      builder: (node) => widget.isAway ? _buildAway(t('home'), node) : HomeView(focusNode: node),
    ),
    for (final view in widget.views)
      _Tab(
        id: view.id!,
        label: view.name ?? '',
        barIcon: iconOf(view),
        builder: (node) => widget.isAway ? _buildAway(view.name ?? '', node) : _once(node, () => tabFor(view, node)),
      ),
    // It also stays while the service is away, because one that comes and goes would move the others.
    if (SeerrState.connected.contains(_session.seerr.state.value))
      _Tab(
        id: _discoverId,
        label: t('discover'),
        count: _session.requests.waiting.value,
        builder: (node) => DiscoverView(focusNode: node),
      ),
    if (_hasHere)
      _Tab(
        id: _hereId,
        label: t('on_this_device'),
        icon: AppIcons.downloaded,
        builder: (node) => HereView(focusNode: node),
      ),
    _Tab(
      id: 'favorites',
      label: t('favorites'),
      icon: AppIcons.favorite,
      builder: (node) => FavoritesView(focusNode: node),
    ),
    _Tab(
      id: _settingsId,
      label: t('settings'),
      icon: AppIcons.settings,
      builder: (node) => SettingsView(focusNode: node),
    ),
    _Tab(
      id: _librariesId,
      label: t('libraries'),
      barIcon: AppIcons.libraries,
      hasName: false,
      builder: (node) => widget.isAway
          ? LibrariesView(views: widget.views, focusNode: node)
          : _once(node, () => LibrariesView(views: widget.views, focusNode: node)),
    ),
  ];

  Widget _buildAway(String place, FocusNode node) => ErrorPanel(
    message: t('away_needs', {'place': place}),
    isAway: true,
    focusNode: node,
    onRetry: () => unawaited((_session.client as HereClient).look()),
  );

  Widget _once(FocusNode node, Widget Function() build) => widget.areKept ? LoadingPanel(focusNode: node) : build();

  /// The places in the bar, by which of them has a page of its own for one library.
  List<_Tab> get _barTabs => [
    for (final id in [_homeId, _librariesId, ?_session.home.thirdPlaceIn(widget.views)?.id, _searchId])
      _tabs[_indexOf(id)],
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hasBar = HomeShell.hasBar(context);
    if (!_hasBar && _tabs[_index].id == _librariesId) {
      _index = _highlighted = _homeIndex;
    }
    _dropPages();
  }

  @override
  void didUpdateWidget(_Tabs old) {
    super.didUpdateWidget(old);
    // All there is to see is here.
    final isLost = widget.isAway && !old.isAway && !_hasChosen;
    _hasHere = _session.here?.hasAny ?? false;
    _renewTabs();
    if (isLost && _hasHere) {
      _index = _highlighted = _indexOf(_hereId);
      _dropPages();
    }
  }

  /// Tabs can appear, move and disappear. The open one stays open for as long as it is there. After it comes the one
  /// someone is about to open.
  void _renewTabs() {
    final (open, old) = (_tabs[_index].id, _tabs);
    final hadFocus = _page.node.hasFocus;
    _tabs = _newTabs();
    final index = _indexOf(open);
    _highlighted = index < 0 && _highlighted == _index
        ? _homeIndex
        : followHighlight(_highlighted, from: [for (final tab in old) tab.id], to: [for (final tab in _tabs) tab.id]);
    _index = index < 0 ? _highlighted : index;
    _dropPages();
    if (index < 0 && hadFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _page.node.requestFocus());
    }
  }

  void _dropPages() {
    final kept = {
      _tabs[_index].id,
      if (_hasBar)
        for (final tab in _barTabs) tab.id,
    };
    final gone = [for (final id in _pages.keys.toSet().difference(kept)) _pages.remove(id)!];
    // After this frame, because what is on its way out still holds them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final page in gone) {
        page.dispose();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _stops = [
      _session.syncPlay.group.listen((_) => setState(() {})),
      _session.player.isUnnoted.listen((_) => setState(() {})),
      _session.devices.current.listen((_) => setState(() {})),
      _session.requests.waiting.listen((_) => setState(_renewTabs)),
      ?ServicesScope.of(context).downloads?.revision.listen((_) {
        if (_hasHere != _session.here!.hasAny) {
          setState(() {
            _hasHere = !_hasHere;
            _renewTabs();
          });
        }
        _showHere();
      }),
      ?_platform.titles?.isAskedFor.listen((_) => _showHere()),
      _session.preferences.thirdPlace.listen((_) => setState(_dropPages)),
      _session.seerr.state.listen((_) {
        setState(_renewTabs);
        _countWaiting();
      }),
    ];
    _countWaiting();
    _showHere();
    _places = _session.places.stream.listen((place) {
      _open(switch (place) {
        Place.search => _indexOf(_searchId),
        // The guide has a page of its own, which `RemoteHost` opens.
        Place.home || Place.guide => _homeIndex,
        Place.discover => _indexOf(_discoverId),
        Place.settings => _indexOf(_settingsId),
      });
      if (place == Place.home) {
        _page.scroll.currentState?.goToTop();
      }
    });
  }

  /// Somebody has asked outside of the app for what is on this device. That is only known once it was read, and by then it
  /// may be gone.
  void _showHere() {
    final isAskedFor = _platform.titles?.isAskedFor;
    final isKnown = (ServicesScope.of(context).downloads?.revision.value ?? 0) > 0;
    if (!isKnown || !(isAskedFor?.value ?? false)) {
      return;
    }

    isAskedFor!.value = false;
    if (!_hasHere) {
      return;
    }

    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
          _open(_indexOf(_hereId));
        }
      })
      ..ensureVisualUpdate();
  }

  void _countWaiting() => unawaited(_session.requests.countWaiting());

  @override
  void dispose() {
    unawaited(_places.cancel());
    for (final stop in _stops) {
      stop();
    }
    _change?.cancel();
    _navigation.dispose();
    for (final page in _pages.values) {
      page.dispose();
    }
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
      setState(() {
        _index = index;
        _dropPages();
      });
      if (_libraryOf(_tabs[index]) case final BaseItemDto library) {
        _session.home.lastLibrary.value = library;
      }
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
    _hasChosen = true;
    _highlighted = index;
    // A finger finds it as it was, without the keyboard of the device over it. A search for nothing has only begun.
    final _Tab(:id) = _tabs[index];
    final isLeftAlone =
        _pages.containsKey(id) && !_hasKeys && (id != _searchId || SearchView.hasTermAt(_pages[id]!.node));
    _show(index);
    if (isLeftAlone) {
      return;
    }

    WidgetsBinding.instance
      ..addPostFrameCallback((_) => (isTop ? _page.node.top : _page.node).requestFocus())
      // Nothing may have changed that is drawn.
      ..ensureVisualUpdate();
  }

  void _select(int index) => index == _index && !_hasKeys ? _goAgain() : _open(index);

  /// Pressing the open place leads to its top, and from there to what is new. A search starts over.
  void _goAgain() {
    if (_page.isScrolled.value) {
      return _page.scroll.currentState!.goToTop();
    }

    if (_tabs[_index].id == _searchId) {
      final old = _pages.remove(_searchId)!;
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      setState(() {});
      return _open(_index);
    }

    PullToLoad.loadIn(_page.scroll.currentContext!);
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
    if (_page.begun.value case final VoidCallback end) {
      end();
    } else if (!_hasBar && !_navigation.hasFocus && _hasKeys) {
      _navigation.requestFocus();
    } else if (_index != _homeIndex) {
      _open(_homeIndex);
    } else if (_isLeftByBack && _page.isScrolled.value) {
      _page.scroll.currentState!.goToTop();
    } else {
      unawaited(leaveApp(context));
    }
  }

  BaseItemDto? _libraryOf(_Tab tab) => widget.views.where((view) => view.id == tab.id).firstOrNull;

  bool _isOneOfMany(_Tab tab) => widget.views.length > 1 && _libraryOf(tab) != null;

  Future<void> _changeLibrary(_Tab tab) async {
    final next = await chooseLibrary(context, widget.views, open: tab.id);
    if (next != null && mounted) {
      _open(_indexOf(next));
    }
  }

  Widget _buildPage(_Tab tab) {
    final page = _pageOf(tab);
    final content = page.contentOf(tab);
    final named = switch (Room.of(context)) {
      _ when !_hasBar => content,
      // Its name stands beside it.
      final Room room when room.isLow && _barTabs.contains(tab) => RoomScope(room: room.besidePlaces, child: content),
      _ when tab.hasName => UnderTitle(
        tab.label,
        node: page.node,
        onSelect: _isOneOfMany(tab) ? () => unawaited(_changeLibrary(tab)) : null,
        child: content,
      ),
      _ => content,
    };
    return _platform.isNear
        ? UnderTop(
            key: page.scroll,
            onChange: (isScrolled) => page.isScrolled.value = isScrolled,
            child: UnderTop(
              top: Room.of(context).barTop,
              height: Sizes.corner,
              onChange: (isUnder) => page.isUnderLine.value = isUnder,
              child: named,
            ),
          )
        : named;
  }

  Widget _buildPages() => _hasBar
      ? Stack(
          fit: StackFit.expand,
          children: [
            for (final (index, tab) in _tabs.indexed)
              if (index == _index || _pages.containsKey(tab.id))
                KeptPage(key: ValueKey(tab.id), isShown: index == _index, child: _buildPage(tab)),
          ],
        )
      : _buildPage(_tabs[_index]);

  /// What someone has to know of themselves that the bar has no room to say.
  ({IconData icon, String label})? get _sign {
    if (_session.player.isUnnoted.value) {
      return (icon: AppIcons.visibilityOff, label: t('unnoted'));
    }

    return _session.syncPlay.group.value == null ? null : (icon: AppIcons.group, label: t('watch_together'));
  }

  Widget _buildBar(BuildContext context) {
    final open = _tabs[_index].id;
    final tabs = _barTabs;
    return PlacesBar(
      focusNode: _navigation,
      places: [
        for (final tab in tabs)
          BarPlace(
            label: tab.label,
            icon: tab.barIcon,
            // It is the way to every library, also to one that was opened while there was a line.
            isOpen: tab.id == open || tab.id == _librariesId && tabs.every((other) => other.id != open),
            onSelect: () => _select(_indexOf(tab.id)),
            onHold: widget.views.any((view) => view.id == tab.id)
                ? () => unawaited(chooseThirdPlace(context, widget.views))
                : null,
          ),
        BarPlace(
          label: _session.account.userName,
          picture: const OwnAvatar(size: PlacesBar.iconSize),
          sign: _sign,
          onSelect: () => unawaited(openPersonMenu(context)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _page.isScrolled,
    builder: (context, isScrolled, child) => Observe(
      _page.begun,
      builder: (context, begun) => PopScope(
        // The system shows beforehand where this leads, so it has to know.
        canPop: _isLeftByBack && _index == _homeIndex && !isScrolled && begun == null,
        onPopInvokedWithResult: (didPop, _) => didPop ? null : _onBack(),
        child: child!,
      ),
    ),
    child: WhileInFront(
      every: waitingLife,
      onTurn: _countWaiting,
      child: NewVersionHost(
        isFree: !widget.areKept && _index == _homeIndex,
        child: WithMusicStrip(
          places: _hasBar ? _buildBar(context) : null,
          child: Stack(
            children: [
              Positioned.fill(
                child: RemoteArea(canFocus: false, onPress: _onContentPress, child: _buildPages()),
              ),
              if (!_hasBar && _platform.isNear) _buildFade(context),
              if (!_hasBar)
                PositionedDirectional(
                  top: Room.of(context).barTop,
                  start: Room.marginsOf(context, inset: 20).start,
                  end: Room.marginsOf(context, inset: 20).end,
                  child: _buildLine(context),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Without it the places could not be read over what has scrolled there.
  Widget _buildFade(BuildContext context) {
    final Room(:barTop, :headTop) = Room.of(context);
    return ValueListenableBuilder(
      valueListenable: _page.isUnderLine,
      builder: (_, isUnder, _) =>
          FadeUnderTop(isShown: isUnder, height: headTop, length: headTop - barTop - Sizes.corner),
    );
  }

  Widget _buildLine(BuildContext context) => Row(
    children: [
      // Long rows of libraries end at the clock instead of running under it.
      Expanded(
        child: RemoteArea(
          canFocus: false,
          // Whoever holds the key to get to the end of the row wants to stop there.
          onPress: (press) => press.key == RemoteKey.right && !press.isRepeat && ScreenCorner.enter(context),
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
                if (tab.id != _librariesId)
                  RowAction(
                    id: tab.id,
                    label: tab.label,
                    icon: tab.icon,
                    count: tab.count,
                    isIconOnly: tab.icon != null,
                    isOn: index == _index,
                    onSelect: () => _select(index),
                  ),
            ],
          ),
        ),
      ),
      const UnnotedSign(padding: EdgeInsetsDirectional.only(start: 20)),
      Observe(
        _session.preferences.hasClock,
        builder: (context, isShown) => isShown
            ? const Padding(padding: EdgeInsetsDirectional.only(start: 20, end: 20), child: Clock())
            : const SizedBox.shrink(),
      ),
      const CornerSpace.beside(),
    ],
  );
}
