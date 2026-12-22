import 'package:core/core.dart';
import 'package:flutter/services.dart';

/// The other apps of the TV, started through `tizen/App.cs`.
class TvApps implements OtherApps {
  const TvApps(this._logger);

  static const _channel = MethodChannel('client/device');

  /// YouTube has another name on some TVs. The browser comes last.
  static const _apps = ['111299001912', '9Ur5IzDKqV.TizenYouTube', null];

  final Logger _logger;

  @override
  Future<bool> open(Uri page) async {
    for (final app in _apps) {
      try {
        await _channel.invokeMethod<void>('open', {'app': app, 'page': '$page'});
        return true;
      } on PlatformException catch (error) {
        _logger.debug('The TV did not open ${app ?? 'its browser'}: ${error.message}');
      }
    }
    return false;
  }
}
