import 'dart:async';

import 'package:flutter/services.dart';

import '../../constants.dart';
import '../../i18n.dart';
import '../platform.dart';

/// The menus that `macos/Runner/MenuBar.swift` builds, which also has the keys for them. It knows every item by a name.
class MacMenus implements AppMenus {
  MacMenus() {
    _channel.setMethodCallHandler((call) async => _chosen.add(MenuChoice.values.byName(call.arguments as String)));
    reading.listen((_) => unawaited(_channel.invokeMethod<void>('show', _texts)));
  }

  static const _channel = MethodChannel('client/menus');

  final _chosen = StreamController<MenuChoice>.broadcast();

  /// Written as macOS writes its own.
  static Map<String, String> get _texts => {
    'about': t('menu_about', {'app': appName}),
    'settings': t('menu_settings'),
    'hide': t('menu_hide', {'app': appName}),
    'hideOthers': t('menu_hide_others'),
    'showAll': t('menu_show_all'),
    'quit': t('menu_quit', {'app': appName}),
    'file': t('menu_file'),
    'close': t('menu_close'),
    'edit': t('menu_edit'),
    'undo': t('menu_undo'),
    'redo': t('menu_redo'),
    'cut': t('cut'),
    'copy': t('copy'),
    'paste': t('paste'),
    'selectAll': t('menu_select_all'),
    'search': t('search'),
    'view': t('menu_view'),
    'zoomReset': t('menu_zoom_reset'),
    'zoomIn': t('menu_zoom_in'),
    'zoomOut': t('menu_zoom_out'),
    'fullScreen': t('menu_full_screen'),
    'fullScreenEnd': t('menu_full_screen_end'),
    'window': t('menu_window'),
    'minimize': t('menu_minimize'),
    'fill': t('menu_fill'),
    'toFront': t('menu_to_front'),
  };

  @override
  Stream<MenuChoice> get chosen => _chosen.stream;

  @override
  void offer(Set<MenuChoice> choices) =>
      unawaited(_channel.invokeMethod<void>('offer', [for (final choice in choices) choice.name]));
}
