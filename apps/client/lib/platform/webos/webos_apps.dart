import 'package:core/core.dart';

import 'tv_services.dart';

/// The other apps of the TV.
class WebosApps implements OtherApps {
  const WebosApps(this._services);

  static const _youTube = 'youtube.leanback.v4';
  static const _browser = 'com.webos.app.browser';

  final TvServices _services;

  @override
  Future<bool> open(Uri page) async {
    final video = YouTubeVideo.tryParse('$page')?.id;
    return video != null && await _start(_youTube, {'contentTarget': 'https://www.youtube.com/tv?v=$video'}) ||
        await _start(_browser, {'target': '$page'});
  }

  Future<bool> _start(String app, TvAnswer wishes) async =>
      await _services.ask('com.webos.applicationManager/launch', {'id': app, 'params': wishes}) != null;
}
