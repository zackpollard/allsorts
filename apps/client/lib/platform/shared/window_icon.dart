import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../../app_icon.dart';
import '../platform.dart';
import 'computer.dart';

/// The icon of the window, and of the app among those that are open. The program itself keeps its own, so another one is
/// shown anew at every start.
class WindowIcon implements IconChoice {
  WindowIcon(KeyValueStore store, this._logger, {required this.reach})
    : icon = Setting.choice(store, 'app_icon', AppIcon.values, initial: AppIcon.values.first) {
    // What stays outside of the window, as in the Start menu, may still have the last one. Another copy of the app has the
    // same settings, but no entry there.
    if (reach == IconReach.everywhere || icon.value != icon.initial) {
      unawaited(_show(icon.value));
    }
  }

  final Logger _logger;

  @override
  final Setting<AppIcon> icon;

  @override
  final IconReach reach;

  @override
  Future<bool> choose(AppIcon icon) async {
    final isShown = await _show(icon);
    if (isShown) {
      this.icon.value = icon;
    }
    return isShown;
  }

  Future<bool> _show(AppIcon icon) async {
    try {
      await Computer.channel.invokeMethod<void>('showIcon', icon.name);
      return true;
    } on PlatformException catch (error) {
      _logger.error('The icon stays as it is', error);
      return false;
    }
  }
}
