import '../constants.dart';
import 'anew_session.dart';
import 'growing_list.dart';
import 'player.dart';

/// Plays a video that the server makes in pieces with a player that begins every video at its beginning, wherever the list
/// says to begin. On a slow line that takes many seconds, and the server has to begin twice. So this one gets a list that
/// begins with the piece it is wanted at. In that the player moves around by itself, and another one begins at the piece of
/// a jump to before that.
class PieceSession extends AnewSession {
  PieceSession({required this.list, required this.offer, required this.open, required this.hangUp});

  final WholeList list;

  /// Where the player finds the list from a place on.
  final Future<Uri> Function(Duration start) offer;
  final Future<PlayerSession> Function(Uri uri) open;

  /// Ends what the player still waits for on this device.
  final void Function() hangUp;

  @override
  Future<({PlayerSession session, Duration start})> openAt(Duration place) async {
    final start = list.pieceAt(place)?.start ?? Duration.zero;
    return (session: await open(await offer(start)), start: start);
  }

  @override
  bool canMoveTo(Duration place, {required Duration start}) => place >= start;

  @override
  void onLeaving() => hangUp();

  /// The pieces themselves say where in the video they belong, and a player may go by that once it reads them.
  @override
  Duration findOrigin({required Duration before, required Duration now, required Duration start}) => [
    before,
    start,
  ].where((origin) => origin <= now + clockSlack).fold(Duration.zero, (last, origin) => origin > last ? origin : last);
}
