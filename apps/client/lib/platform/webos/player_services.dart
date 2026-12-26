import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import 'tv_services.dart';

/// What the player needs that only other services of the TV know. A TV may refuse any of it to an app, and one that said no is
/// not asked again.
class PlayerServices {
  PlayerServices(this._services, {required Logger logger, required String appId}) : _logger = logger, _appId = appId;

  final TvServices _services;
  final Logger _logger;

  /// The name that the TV knows the app by.
  final String _appId;
  String? _said;

  /// The kind of HDR that the screen shows. Null when the TV does not say, and also when it says that this is none: for
  /// that the app has films in HDR converted, and nobody has seen yet that it is worth so much.
  Future<VideoRangeType?> askShownRange() async {
    final answer = await _ask('com.webos.service.videooutput/getStatus');
    final said = switch (answer?['video']) {
      final List<Object?> outputs => outputs.map(_readShown).nonNulls.firstOrNull,
      _ => null,
    };
    if (said != _said) {
      _logger.debug('The TV says that it shows ${_said = said}');
    }
    return findHdr(said);
  }

  /// Null for a part of the screen that shows nothing, or something else.
  String? _readShown(Object? output) => switch (output) {
    {'connected': true, 'appId': final String app, 'videoInfo': {'hdrType': final String kind}} when app == _appId =>
      kind,
    _ => null,
  };

  /// From 0 to 1, of the [film] that has this name.
  Future<void> changeVolume(String film, double volume) =>
      _ask('com.webos.media/setVolume', {'mediaId': film, 'volume': (volume * 100).round()});

  Future<TvAnswer?> _ask(String address, [TvAnswer question = const {}]) async =>
      _services.hasRefused(address) ? null : await _services.ask(address, question);
}

/// The kind of HDR that a TV means by a name. Null for none.
VideoRangeType? findHdr(String? name) => switch (name?.toLowerCase()) {
  final name? when name.contains('dolby') => VideoRangeType.dovi,
  final name? when name.contains('hlg') => VideoRangeType.hlg,
  final name? when name.contains('hdr') => VideoRangeType.hdr10,
  _ => null,
};
