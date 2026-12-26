import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../ports.dart';
import 'cast_page.dart';

/// What the server knows about whatever plays on Chromecasts for one person.
class CastServer {
  const CastServer({required JellyfinClient client, required String userId, required Logger logger})
    : _client = client,
      _userId = userId,
      _logger = logger;

  /// What the page calls itself at the server.
  static const _pageClient = 'Chromecast';

  final JellyfinClient _client;
  final String _userId;
  final Logger _logger;

  /// Whether something plays there, or just the title with [itemId]. Null when the server does not answer.
  Future<bool?> isOn([String? itemId]) async {
    try {
      return (await _findPages(itemId)).isNotEmpty;
    } on ApiException catch (error) {
      _logger.debug('Could not ask the server what plays on the Chromecast: $error');
      return null;
    }
  }

  /// The title that plays on the device with [deviceId]. Each but the first is one from when it begins to load.
  Future<String?> findTitle(String deviceId) async {
    try {
      return (await _findPages(null, deviceId: deviceId)).firstOrNull?.nowPlayingItem?.id;
    } on ApiException catch (error) {
      _logger.debug('Could not ask the server what plays on the Chromecast: $error');
      return null;
    }
  }

  /// Whether the server makes 4K for the page on the device with [deviceId], has only its processor for that, and not a
  /// single picture yet. Of one that has ended it still says the size, but no speed.
  Future<bool> isStruggling(String deviceId) async {
    try {
      final sessions = await _client.session.getSessions();
      final made = sessions.where((session) => session.deviceId == deviceId).firstOrNull?.transcodingInfo;
      return made != null &&
          made.isVideoDirect == false &&
          made.hardwareAccelerationType == HardwareAccelerationType.none &&
          (made.width ?? 0) > castLessWidth &&
          made.framerate == 0;
    } on ApiException catch (error) {
      _logger.debug('Could not ask the server what it converts for the Chromecast: $error');
      return false;
    }
  }

  Future<List<SessionInfoDto>> _findPages(String? itemId, {String? deviceId}) async => [
    for (final session in await _client.session.getSessions())
      if (session.client == _pageClient && session.userId == _userId)
        if (deviceId == null || session.deviceId == deviceId)
          if (session.nowPlayingItem?.id case final id? when itemId == null || id == itemId) session,
  ];

  /// Ends what the server converts for good. A stop is answered at once after that, and two seconds later without it.
  /// Every play has an [id] of its own, so nobody loses one that has begun since. Completes with the first answer.
  Future<void> endConversion(String id) {
    unawaited(_keepEnded(id));
    return _endConversion(id);
  }

  Future<void> _keepEnded(String id) async {
    for (var tries = 0; tries < castEndTries; tries++) {
      await Future<void>.delayed(castEndInterval * (1 << tries));
      unawaited(_endConversion(id));
    }
  }

  Future<void> _endConversion(String id) async {
    try {
      await _client.send(
        'DELETE',
        '/Videos/ActiveEncodings',
        query: {'deviceId': _client.identity.deviceId, 'playSessionId': id},
      );
    } on ApiException catch (error) {
      // A minute after the last news of it the server ends it by itself.
      _logger.debug('Could not end what the server converts for the Chromecast: $error');
    }
  }

  /// Tells of a stop in the name of the page on the device with [deviceId], which could not. Says nothing when the server
  /// knows of it, so that nothing counts twice.
  Future<void> reportStop(CastStop stop, {required String deviceId}) async {
    try {
      for (var tries = 0; tries < castReportTries; tries++) {
        final page = (await _findPages(stop.itemId, deviceId: deviceId)).firstOrNull;
        if (page == null) {
          return;
        }

        await _reportStop(stop, as: page);
        await Future<void>.delayed(castReportInterval);
      }
    } on ApiException catch (error) {
      _logger.debug('Could not tell the server where the Chromecast stopped: $error');
    }
  }

  Future<void> _reportStop(CastStop stop, {required SessionInfoDto as}) async {
    final SessionInfoDto(:client, :applicationVersion, :deviceName, :deviceId) = as;
    final asPage = JellyfinClient(
      route: _client.route,
      identity: ClientIdentity(
        client: client!,
        version: applicationVersion ?? '',
        device: deviceName ?? '',
        deviceId: deviceId ?? '',
      ),
      transport: _client.transport,
      token: _client.token,
    );
    await asPage.session.reportPlaybackStopped(
      body: PlaybackStopInfo.of(itemId: stop.itemId, mediaSourceId: stop.sourceId, positionTicks: stop.place.inTicks),
    );
  }

  /// How many bits per second a version of a title has. Null when the server does not say.
  Future<int?> findRate(String itemId, {String? sourceId}) async {
    try {
      final sources = (await _client.library.getItem(itemId: itemId)).mediaSources;
      return sources.where((source) => source.id == sourceId).firstOrNull?.bitrate;
    } on ApiException catch (error) {
      _logger.debug('Could not ask the server how large a film is: $error');
      return null;
    }
  }
}
