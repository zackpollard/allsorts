import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';
import '../ports.dart';
import 'server_clock.dart';

/// What one member tells its group. Nothing here throws: a request that fails is handed to
/// [onFailed], because whoever asked is only waiting for the group to act.
class GroupRequests {
  GroupRequests({
    required JellyfinClient client,
    required ServerClock clock,
    required Logger logger,
    required this.onFailed,
  }) : _client = client,
       _clock = clock,
       _logger = logger;

  final JellyfinClient _client;
  final ServerClock _clock;
  final Logger _logger;
  final void Function(Exception error) onFailed;

  /// Returns whether the server took it, which does not mean that the group will do it.
  Future<bool> send(Future<void> Function(SyncPlayApi api) request) async {
    try {
      await request(_client.syncPlay);
      return true;
    } on Exception catch (error) {
      _logger.debug('The group was not told: $error');
      onFailed(error);
      return false;
    }
  }

  /// Asks to go on from here, and thereby where the group is: the answer says what to do.
  Future<bool> ready(String entryId, {required Duration position, required bool isPlaying}) => send(
    (api) => api.syncPlayReady(
      body: ReadyRequestDto.of(
        when: _clock.now,
        positionTicks: position.inTicks,
        isPlaying: isPlaying,
        playlistItemId: entryId,
      ),
    ),
  );

  /// Asks the others to wait.
  Future<bool> buffering(String entryId, {required Duration position}) => send(
    (api) => api.syncPlayBuffering(
      body: BufferRequestDto.of(
        when: _clock.now,
        positionTicks: position.inTicks,
        isPlaying: true,
        playlistItemId: entryId,
      ),
    ),
  );

  Future<bool> ignore({required bool isIgnored}) =>
      send((api) => api.syncPlaySetIgnoreWait(body: IgnoreWaitRequestDto.of(ignoreWait: isIgnored)));
}
