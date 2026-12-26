import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'inner_subtitles.dart';

/// Something that happened in a player without being asked for.
sealed class PlayerEvent {
  const PlayerEvent();
}

class PlayerEnded extends PlayerEvent {
  const PlayerEnded();
}

class PlayerFailed extends PlayerEvent {
  const PlayerFailed(this.reason, {this.isRefusal = false, this.isDecoderLost = false});

  final String reason;

  /// See [PlayerException.isRefusal].
  final bool isRefusal;

  /// Whether what decodes the video gave up on it in the middle.
  final bool isDecoderLost;
}

/// The device paused it by itself, because someone calls, another app plays or the headphones were pulled out. Said
/// again whenever the device does not let it play after [PlayerSession.play]. A pause that was asked for is not said.
class PlayerInterrupted extends PlayerEvent {
  const PlayerInterrupted({this.isBrief = false});

  /// Whether the device means to give the sound back, as during a call. Not so once another app took over for good, or
  /// the headphones are gone: going on by itself then would surprise everyone in the room.
  final bool isBrief;
}

/// The device lets it play again after [PlayerInterrupted]. Only said where the device wants what played to go on, as
/// Android does after a call, and not once [PlayerSession.pause] was asked for since. The device took the sound from
/// the app and not from one player, so whichever is open by then says it, also one that was never asked to play.
class PlayerReleased extends PlayerEvent {
  const PlayerReleased();
}

/// What the screen shows right now: a kind of HDR, or SDR. [isConverted] when the player made ordinary colours of a video
/// in HDR by itself, so that it looks right on a screen without.
typedef ShownRange = ({VideoRangeType range, bool isConverted});

/// What makes pictures of a video. The processor can do so too, but takes more power, and may be too slow for large ones.
enum PictureDecoder { graphicsChip, processor }

/// How the pictures of a video get on the screen. The [name] of what decodes them tells more to people who know it.
/// [dropped] is how many came too late to be shown, and [screenRate] how many the screen shows a second. [tries] is how
/// often the player began until the first of them came. Null for what the device does not say.
typedef PictureWork = ({PictureDecoder decoder, String? name, int? dropped, double? screenRate, int? tries});

class PlayerException implements Exception {
  const PlayerException(this.reason, {this.isRefusal = false});

  final String reason;

  /// The player says that it does not know what is in the file, so trying it again changes nothing.
  final bool isRefusal;

  @override
  String toString() => 'Player failed: $reason';
}

/// The server has nothing to play at this address, as for a channel whose sender is still busy with the last one.
class StreamRefused extends PlayerException {
  const StreamRefused(super.reason);
}

/// There is no player here, or it lacks what it needs for any video. So no other way of getting this one helps.
class PlayerMissing extends PlayerException {
  const PlayerMissing([super.reason = 'There is none']);
}

/// How loud the player is within what the device is set to.
class PlaybackVolume {
  const PlaybackVolume({this.level = highest, this.isMuted = false});

  static const highest = 100;

  final int level;
  final bool isMuted;

  double get factor => isMuted ? 0 : level / highest;
}

/// How a video comes in, as far as the device can say.
class Arrival {
  const Arrival({this.received, this.waiting, this.busy, this.buffered});

  /// Counts the bytes that came in over the network, from anywhere on, and only grows.
  final int? received;

  /// How many of them wait in a connection, because whoever reads from it has no room for them yet.
  final int? waiting;

  /// For how long something was coming in, from anywhere on. It only grows, and rests whenever the player does.
  final Duration? busy;

  /// How much video waits to be shown.
  final Duration? buffered;
}

/// Plays one stream. Closing it at any time makes calls still waiting on it fail, but for [getShownRange],
/// [getPictureWork], [getArrival] and [listSubtitles]: those never fail, and may have nothing to tell.
abstract interface class PlayerSession {
  Stream<PlayerEvent> get events;

  /// Completes when the stream can start. [start] is where it will be told to jump next. A player that can begin there need
  /// not fetch the beginning first, nor show it. Throws [PlayerException].
  Future<void> prepare({Duration? start});

  Future<void> play();

  Future<void> pause();

  /// Completes when the picture is there. Throws [PlayerException] rather than wait forever, or be somewhere else. Of a
  /// video that is still being made a player may not know everything yet that the server has.
  Future<void> seek(Duration position);

  /// Picks an audio track. [find] hears how many the player lists, which can be fewer than there are in the file, and
  /// says which of them it is. Returns false when that is none, or when the player cannot.
  Future<bool> selectAudio(int? Function(int count) find);

  /// The subtitles in the file, in the order that they have there. Empty for a player that cannot hand out any.
  Future<List<InnerTrack>> listSubtitles();

  /// Hands out one of [listSubtitles] by its place there, without drawing it: at once what it has of it from now on, and
  /// more as it reads on. After a jump some may come again. That goes on until nobody listens any more, and changes
  /// nothing of what plays. An error says that nothing comes after all.
  Stream<List<InnerPiece>> readSubtitles(int place);

  /// Plays faster or slower than normal, which is 1. Returns false when it cannot.
  Future<bool> setSpeed(double speed);

  Future<Duration> getPosition();

  /// Null when the device does not say what the screen shows.
  Future<ShownRange?> getShownRange();

  /// Null when the device does not say, or when there is no picture.
  Future<PictureWork?> getPictureWork();

  Future<Arrival> getArrival();

  /// Has the rest come in with this many bits a second, which has to be one of those that the video was offered in. What is
  /// there already is shown as it is. Only asked of players that say [PlaybackCapabilities.hasQualities].
  Future<void> setBitrate(int bitrate);

  /// From 0 to 1, below whatever the device itself is set to.
  Future<void> setVolume(double volume);

  Future<void> close();
}

/// How a picture that does not have the shape of the screen is shown.
enum PictureShape {
  /// Whole, with bars beside it.
  fit,

  /// Filling the screen, with the edges cut off.
  zoom,

  /// Filling the screen, out of shape.
  stretch,
}

/// What the server knows of the picture in a video, which players cannot always tell. The [aspectRatio] is its width over
/// its height, as it is meant to look, and the [frameRate] how many pictures a second there are. Null leaves either to the
/// player. The screen changes to suit the rate only where it [mayScreenFollow], because some go black for that.
typedef ExpectedPicture = ({double? aspectRatio, double? frameRate, bool mayScreenFollow});

/// A song that will be opened at this address, once the one before is over. See [PlayerSession.setVolume].
typedef NextSong = ({Uri uri, double volume});

/// The device's own video player. Each platform supplies one.
abstract interface class VideoPlayer {
  /// [isGrowing] says that the video is still being made, so that it comes in no faster than it is watched and may take
  /// a while to begin. With a [picture], a player that finds none refuses, rather than play only the sound of a film. The
  /// same goes for sound where the server says that the file [hasSound], for players that leave out what they do not know.
  ///
  /// Of what [isSoundAlone] nobody sees the picture, if there is one. A player that decodes none meanwhile spares the device.
  /// Throws [PlayerException].
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  });

  /// Holds for the video that plays now and all that follow.
  void setPictureShape(PictureShape shape);

  /// The [next] song begins by itself at the very end of the one that is open now, and goes on when it is opened soon
  /// after. Null takes that back, also once it has begun, as long as nobody has opened it. Naming the same one again only
  /// changes its volume. Only asked of players that are [PlaybackCapabilities.isGapless].
  void expect(NextSong? next);

  /// Nothing follows for now, so the screen may go back to how it was before the first video. Between two of them this is
  /// not called, however long that takes.
  void rest();
}

/// The device has one player, so opening and closing it wait for each other. Everyone who uses the
/// app shares these turns, because the last person's player may still be closing.
class PlayerTurns {
  Future<void> _last = Future.value();

  Future<T> take<T>(Future<T> Function() run) {
    final turn = _last.then((_) => run());
    _last = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }
}

/// A piece of a video that this device fetches before the player asks for it.
abstract interface class PieceAhead {
  /// Where the player finds it on this device: what has come of it at once, and the rest as it comes.
  Uri get address;

  /// How many bytes have come.
  int get received;

  /// Completes once all of it has come. Throws [PlayerException].
  Future<void> get whole;

  /// Gives back the room that it takes. Whoever asks for it after that gets it from the server.
  void drop();
}

/// Reads the server's lists of video pieces, and offers the player a list of our own.
abstract interface class PlaylistRelay {
  /// Throws [PlayerException], also when it takes longer than [limit]: a server that still makes the first pieces only
  /// answers once they are there.
  Future<String> read(Uri uri, {Duration limit = playlistLimit});

  /// The text at an address from a byte on. Null when the server does not hand out parts, or has nothing there.
  /// Throws [PlayerException].
  Future<String?> readFrom(Uri uri, int from);

  /// How many bytes there are at an address, without fetching them. Null when the server does not say.
  /// Throws [PlayerException].
  Future<int?> getSize(Uri uri);

  /// Begins to fetch a piece that the player will want soon. Throws [PlayerException].
  Future<PieceAhead> fetch(Uri uri);

  /// An address on this device that answers with [list], until the next offer.
  Future<Uri> offer(Future<String> Function() list);

  /// The same for a finished video in several qualities, by how many bits a second they take, and with the one to begin
  /// with at the front. [read] gives the list of the pieces of one, as soon as the player wants it.
  Future<Uri> offerQualities(List<int> bitrates, Future<String?> Function(int bitrate) read);

  /// Ends what a player still reads here, and says no to all it asks for until the next offer. One that closes would
  /// wait for that. What [fetch] has begun goes on, because it is for the next one.
  void hangUp();
}
