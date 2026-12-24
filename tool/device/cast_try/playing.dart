import '../../../packages/cast/lib/cast.dart';

/// The channel on which Jellyfin's page takes its commands, and says what it does.
const jellyfinNamespace = 'urn:x-cast:com.connectsdk';
const ticksPerSecond = 10 * 1000 * 1000;

/// Such as 10:05. The server and the devices do not agree on more than that.
String clock(double? seconds) =>
    seconds == null ? 'nowhere' : '${seconds.floor() ~/ 60}:${'${seconds.floor() % 60}'.padLeft(2, '0')}';

/// What plays, put together from all that the page and Google's player in it say.
class Playing {
  String? item, state, kind, error;
  Object? audio, subtitles;
  int? session;
  double? at;

  /// Where the film began that the server makes. Its player counts from there, and only names it now and then.
  double _begin = 0;

  /// Whether the page has said anything about a film. It does not hear the first words after its start.
  bool isAnswering = false;

  bool get isMoving => state == 'PLAYING';
  bool get isPaused => state == 'PAUSED';
  bool get isIdle => state == null || state == 'IDLE';

  void hear(CastMessage message) {
    switch ((message.namespace, message.words)) {
      case (mediaNamespace, {'type': 'MEDIA_STATUS', 'status': [final Json said, ...]}):
        _hearPlayer(said);
      case (mediaNamespace, {'type': 'MEDIA_STATUS', 'status': []}):
        state = 'IDLE';
      case (mediaNamespace, {'type': 'LOAD_FAILED' || 'LOAD_CANCELLED' || 'INVALID_REQUEST' || 'INVALID_PLAYER_STATE'}):
        error = message.text;
      case (jellyfinNamespace, {'type': 'error' || 'playbackerror' || 'connectionerror'}):
        error = message.text;
      case (jellyfinNamespace, {'data': {'PlayState': final Json said}}):
        _hearPage(said);
    }
  }

  void _hearPlayer(Json said) {
    if (said case {'playerState': final String playerState}) {
      state = playerState;
    }
    if (said case {'mediaSessionId': final int number}) {
      session = number;
    }
    if (said case {'idleReason': 'ERROR'}) {
      error = 'The player gave up';
    }
    if (said case {'media': {'contentType': final String contentType}}) {
      kind = contentType;
      isAnswering = true;
    }
    if (said case {'media': {'customData': {'itemId': final String id} && final Json about}}) {
      item = id;
      _begin = switch (about) {
        {'canClientSeek': false, 'startPositionTicks': final num ticks} => ticks / ticksPerSecond,
        _ => 0,
      };
    }
    if (said case {'currentTime': final num seconds}) {
      at = _begin + seconds;
    }
  }

  void _hearPage(Json said) {
    isAnswering = true;
    // There is nothing in it when nothing plays.
    if (said case {'ItemId': final String id, 'PositionTicks': final num ticks} when id.isNotEmpty) {
      item = id;
      at = ticks / ticksPerSecond;
      audio = said['AudioStreamIndex'];
      subtitles = said['SubtitleStreamIndex'];
    }
  }
}
