import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_abilities.dart';
import '../music/music_facts.dart';
import '../ports.dart';

/// Where things are with a Chromecast.
enum CastStep {
  /// The line to it is made, or made again.
  connecting,

  /// The page comes up there, or the film is on its way to it.
  starting,

  /// The page has taken the film, but nothing of it has come for [castPatience]. The server may still be converting it.
  /// It ends with [ready] or with a trouble, and nobody knows when.
  waiting,

  /// It plays, or waits for something to play.
  ready,
}

/// What went wrong with a Chromecast.
enum CastTrouble {
  /// It does not answer, or only says no.
  unanswered,

  /// It does not begin with the page for a film, however often it is asked.
  refused,

  /// It does not reach the server at [CastNews.server].
  outOfReach,

  /// The server does not answer us.
  serverAway,

  /// The server has ended the sign-in of the person.
  signedOut,

  /// It was told what to play, and gave up before anything of it came.
  gaveUp,

  /// The film was there, and ended by itself right away or with an error.
  stopped,

  /// It cannot do this at all. What plays there goes on.
  impossible,

  /// Channels and recordings that still run do not go there yet.
  live,

  /// It is a speaker, and this has a picture.
  noPicture,

  /// Somebody uses it for something else, or it did not come back after the line was cut. Everything plays here again.
  gone;

  /// Whether what was sent there did not come, or broke off. Somebody may want to see it here then.
  bool get isEnd => this == refused || this == outOfReach || this == gaveUp || this == stopped;
}

extension CastLimits on CastNeighbour {
  /// Why [item] cannot go there at all. Null when it can.
  CastTrouble? findObstacle(BaseItemDto item) => switch (item) {
    _ when item.isTvChannel || item.isRecordingNow => CastTrouble.live,
    _ when !hasPicture && !item.isHeard && !item.isMusic => CastTrouble.noPicture,
    _ => null,
  };
}

/// How it goes with a Chromecast that was chosen.
class CastNews {
  const CastNews(this.device, {this.step, this.trouble, this.server});

  final CastNeighbour device;

  /// Null when there is a [trouble].
  final CastStep? step;
  final CastTrouble? trouble;

  /// Where the device was to find the server. Null until that is known.
  final Uri? server;
}
