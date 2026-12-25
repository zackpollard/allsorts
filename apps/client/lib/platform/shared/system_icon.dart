import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../../app_icon.dart';
import '../platform.dart';

/// The icon where the system keeps it, also through an update, so nothing else has to.
class SystemIcon implements IconChoice {
  SystemIcon(
    this._logger, {
    required Future<AppIcon> Function() find,
    required Future<void> Function(AppIcon icon) show,
  }) : _show = show {
    unawaited(_find(find));
  }

  final Logger _logger;
  final Future<void> Function(AppIcon icon) _show;

  @override
  final Observable<AppIcon?> icon = Observable(null);

  @override
  IconReach get reach => IconReach.everywhere;

  Future<void> _find(Future<AppIcon> Function() find) async {
    try {
      final found = await find();
      // Somebody may have been quicker.
      icon.value ??= found;
    } on PlatformException catch (error) {
      _logger.debug('No word about the icon: ${error.message}');
    }
  }

  @override
  Future<bool> choose(AppIcon icon) async {
    try {
      await _show(icon);
    } on PlatformException catch (error) {
      _logger.error('The icon stays as it is', error);
      return false;
    }

    this.icon.value = icon;
    return true;
  }
}
