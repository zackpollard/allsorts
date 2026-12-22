import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/button_row.dart';
import '../components/load_view.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'browse_view.dart';
import 'details_screen.dart';
import 'exit_dialog.dart';
import 'home_view.dart';
import 'search_view.dart';
import 'settings_view.dart';

/// Opens an item the way its kind asks for.
void openItem(BuildContext context, BaseItemDto item) {
  final screen = item.isContainer
      ? ColoredBox(
          color: Palette.background,
          child: BrowseView(parent: item, title: item.name),
        )
      : DetailsScreen(itemId: item.id!);
  unawaited(Navigator.of(context).push(screenRoute<void>(screen)));
}

/// The first screen after signing in: navigation above, the chosen part below.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: LoadView(
      load: SessionScope.of(context).library.getViews,
      builder: (context, views) => _Tabs(views: views),
    ),
  );
}

class _Tab {
  const _Tab({required this.label, required this.builder, this.icon});

  final String label;
  final IconData? icon;
  final Widget Function(FocusNode node) builder;
}

class _Tabs extends StatefulWidget {
  const _Tabs({required this.views});

  final List<BaseItemDto> views;

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  /// Search comes first in the row, but home is where you start.
  static const _homeIndex = 1;

  final _navigation = FocusNode();
  final _content = FocusNode();
  int _index = _homeIndex;
  int _highlighted = _homeIndex;
  Timer? _change;

  late final _tabs = [
    _Tab(
      label: t('search'),
      icon: AppIcons.search,
      builder: (node) => SearchView(focusNode: node),
    ),
    _Tab(
      label: t('home'),
      builder: (node) => HomeView(views: widget.views, focusNode: node),
    ),
    for (final view in widget.views)
      _Tab(
        label: view.name ?? '',
        builder: (node) => BrowseView(parent: view, focusNode: node),
      ),
    _Tab(
      label: t('settings'),
      icon: AppIcons.settings,
      builder: (node) => SettingsView(focusNode: node),
    ),
  ];

  @override
  void dispose() {
    _change?.cancel();
    _navigation.dispose();
    _content.dispose();
    super.dispose();
  }

  /// Waits for the highlight to rest, so passing over a library does not load it.
  void _onHighlight(int index) {
    _highlighted = index;
    _change?.cancel();
    _change = Timer(backdropDelay, () => setState(() => _index = index));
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
            child: KeyedSubtree(key: ValueKey(_index), child: _tabs[_index].builder(_content)),
          ),
        ),
        Positioned(
          top: 24,
          left: Sizes.gutter - 20,
          right: Sizes.gutter - 20,
          child: Align(
            alignment: Alignment.centerLeft,
            child: ButtonRow(
              focusNode: _navigation,
              isQuiet: true,
              onHighlight: _onHighlight,
              onPress: (press) {
                if (press.key == RemoteKey.down) {
                  _open(_highlighted);
                }
                return press.key == RemoteKey.down;
              },
              actions: [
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
      ],
    ),
  );
}
