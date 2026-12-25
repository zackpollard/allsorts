import '../library/item_facts.dart';
import 'anew_session.dart';
import 'player.dart';

/// Plays the sound of a film that the server makes on the way and sends in one go, see [PlaybackPlan.isOneWay]. Nobody can
/// move around in that.
class SoundSession extends AnewSession {
  SoundSession({required Uri uri, required VideoPlayer player}) : _uri = uri, _player = player;

  final Uri _uri;
  final VideoPlayer _player;

  /// How often it was opened.
  int _openings = 0;

  /// It is still being made, so a line that breaks cannot be taken up again where it was.
  @override
  Future<({PlayerSession session, Duration start})> openAt(Duration place) async =>
      (session: await _player.open(_uriFrom(place), isGrowing: true, isSoundAlone: true), start: place);

  /// The server hands out what it has under a name, wherever that began, and drops it a while after the line is closed.
  Uri _uriFrom(Duration start) {
    final known = _uri.queryParameters;
    return _uri.replace(
      queryParameters: {
        ...known,
        'startTimeTicks': '${start.inTicks}',
        if (_openings++ > 0) 'playSessionId': '${known['playSessionId']}-$_openings',
      },
    );
  }
}
