import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';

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
      final sessions = await _client.session.getSessions();
      final titles = sessions
          .where((session) => session.client == _pageClient && session.userId == _userId)
          .map((session) => session.nowPlayingItem?.id)
          .nonNulls;
      return itemId == null ? titles.isNotEmpty : titles.contains(itemId);
    } on ApiException catch (error) {
      _logger.debug('Could not ask the server what plays on the Chromecast: $error');
      return null;
    }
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
