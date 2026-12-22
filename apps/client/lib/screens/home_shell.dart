import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/clock.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'exit_dialog.dart';
import 'find_server.dart';
import 'favorites_view.dart';
import 'home_view.dart';
import 'music/music_sign.dart';
import 'open_item.dart';
import 'people_screen.dart';
import 'remote/control_screen.dart';
import 'remote/device_panel.dart';
import 'remote/group_panel.dart';
import 'search_view.dart';
import 'settings/settings_view.dart';

/// The first screen after signing in: navigation above, the chosen part below.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: LoadView(
      load: SessionScope.of(context).library.getViews,
      reloadOn: SessionScope.of(context).home.viewsRevision,
      builder: (context, views) => _Tabs(views: views),
      onFailure: (context, error, retry) => ErrorPanel(
        message: _describe(error),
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
            onSelect: () => unawaited(_openPeople(context)),
          ),
        ],
      ),
    ),
  );

  /// The server refuses everything outside the hours someone may use it.
  String _describe(Object error) =>
      error is RequestRejected && error.statusCode == 403 ? t('error_refused') : describeError(error);

  Future<void> _findServer(BuildContext context, VoidCallback retry) async {
    final accounts = ServicesScope.of(context).accounts;
    final account = SessionScope.of(context).account;
    final server = await findServer(context, account);
    if (server == null || !context.mounted) {
      return;
    }

    if (server.id != account.serverId) {
      return openSignIn(context, server);
    }

    retry();
    accounts.startOver();
  }
}

class _Tab {
  const _Tab({required this.id, required this.label, required this.builder, this.icon});

  final String id;
  final String label;
  final IconData? icon;
  final Widget Function(FocusNode node) builder;
}

/// The other people first, because switching is what this menu is for.
Future<void> _openPeople(BuildContext context) async {
  final Session(:syncPlay, :devices) = SessionScope.of(context);
  final accounts = ServicesScope.of(context).accounts;
  final active = SessionScope.of(context).account;
  final others = accounts.all.value.where((account) => account.id != active.id);
  final choice = await showOptions<void Function()>(
    context,
    title: active.userName,
    options: [
      for (final account in others)
        Option(
          value: () => unawaited(switchTo(context, account)),
          label: account.userName,
          detail: account.isSignedOut ? t('signed_out') : account.serverName,
          picture: Avatar(account: account, size: 38),
        ),
      if (syncPlay.canJoin)
        Option(
          value: () => unawaited(openGroups(context)),
          label: t('watch_together'),
          detail: syncPlay.group.value?.name,
          icon: AppIcons.group,
        ),
      Option(
        value: () => unawaited(openDevices(context)),
        label: t('play_on'),
        detail: devices.current.value?.name,
        icon: AppIcons.cast,
      ),
      Option(value: () => addPerson(context), label: t('add_person'), icon: AppIcons.add),
      Option(value: () => unawaited(accounts.activate(null)), label: t('manage_people'), icon: AppIcons.person),
    ],
  );
  if (context.mounted) {
    choice?.value();
  }
}

class _Tabs extends StatefulWidget {
  const _Tabs({required this.views});

  final List<BaseItemDto> views;

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  /// Where you start.
  static const _homeId = 'home';

  final _navigation = FocusNode();
  final _content = FocusNode();
  late List<_Tab> _tabs = _newTabs();
  late int _index = _homeIndex;
  late int _highlighted = _index;
  Timer? _change;
  late final StreamSubscription<Place> _places;
  late final Session _session = SessionScope.of(context);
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
      builder: (node) => HomeView(views: widget.views, focusNode: node),
    ),
    for (final view in widget.views) _Tab(id: view.id!, label: view.name ?? '', builder: (node) => tabFor(view, node)),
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

  /// Libraries can appear, move and disappear. The open one stays open for as long as it is there.
  @override
  void didUpdateWidget(_Tabs old) {
    super.didUpdateWidget(old);
    final (open, highlighted) = (_tabs[_index].id, _tabs[_highlighted].id);
    _tabs = _newTabs();
    final hadFocus = _content.hasFocus;
    final index = _indexOf(open);
    _index = index < 0 ? _homeIndex : index;
    _highlighted = _indexOf(highlighted) < 0 ? _index : _indexOf(highlighted);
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
    ];
    _places = _session.places.stream.listen(
      (place) => _open(switch (place) {
        Place.search => 0,
        Place.home => _homeIndex,
        Place.settings => _tabs.length - 1,
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_places.cancel());
    for (final stop in _stops) {
      stop();
    }
    _change?.cancel();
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
    _change = Timer(backdropDelay, () => setState(() => _index = _highlighted));
  }

  /// These stand before the tabs, and open a menu instead of a page.
  List<RowAction> get _menus => [
    RowAction(
      label: t('switch_person'),
      picture: Observe(
        ServicesScope.of(context).accounts.all,
        builder: (context, accounts) => Avatar(account: _newest(accounts), size: 30),
      ),
      isIconOnly: true,
      onSelect: () => unawaited(_openPeople(context)),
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

  /// The picture and name may have changed since signing in.
  Account _newest(List<Account> accounts) {
    final account = _session.account;
    return accounts.where((other) => other.id == account.id).firstOrNull ?? account;
  }

  void _open(int index) {
    _change?.cancel();
    setState(() => _index = _highlighted = index);
    WidgetsBinding.instance.addPostFrameCallback((_) => _content.requestFocus());
  }

  bool _onContentPress(RemotePress press) {
    if (press.key != RemoteKey.up) {
      return false;
    }

    _navigation.requestFocus();
    return true;
  }

  void _onBack() {
    if (!_navigation.hasFocus) {
      _navigation.requestFocus();
    } else if (_index != _homeIndex) {
      _open(_homeIndex);
    } else {
      unawaited(confirmExit(context));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) => didPop ? null : _onBack(),
    child: Stack(
      children: [
        Positioned.fill(
          child: RemoteArea(
            canFocus: false,
            onPress: _onContentPress,
            child: KeyedSubtree(key: ValueKey(_tabs[_index].id), child: _tabs[_index].builder(_content)),
          ),
        ),
        Positioned(
          top: 24,
          left: Sizes.gutter - 20,
          right: Sizes.gutter - 20,
          child: Row(
            children: [
              // Long rows of libraries end at the clock instead of running under it.
              Expanded(
                child: ClipRect(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    heightFactor: 1,
                    child: RemoteArea(
                      canFocus: false,
                      // Whoever holds the key to get to the end of the row wants to stop there.
                      onPress: (press) =>
                          press.key == RemoteKey.right && !press.isRepeat && MusicSignArea.enter(context),
                      child: ButtonRow(
                        focusNode: _navigation,
                        isQuiet: true,
                        isOpenEnded: true,
                        onHighlight: _onHighlight,
                        onPress: (press) {
                          if (press.key == RemoteKey.down) {
                            _open(_highlighted);
                          }
                          return press.key == RemoteKey.down;
                        },
                        actions: [
                          ..._menus,
                          for (final (index, tab) in _tabs.indexed)
                            RowAction(
                              label: tab.label,
                              icon: tab.icon,
                              isIconOnly: tab.icon != null,
                              isOn: index == _index,
                              onSelect: () => _open(index),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Observe(
                SessionScope.of(context).preferences.hasClock,
                builder: (context, isShown) => isShown
                    ? const Padding(padding: EdgeInsetsDirectional.only(start: 20, end: 20), child: Clock())
                    : const SizedBox.shrink(),
              ),
              const MusicSignSpace.beside(),
            ],
          ),
        ),
      ],
    ),
  );
}
