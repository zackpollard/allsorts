import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/artwork.dart';

/// What is on, as a device writes it down outside of this app. It is the same object for as long as nothing in it
/// changes, so a device has to take it over only when it is another one.
class PlayingTitle {
  const PlayingTitle({
    required this.id,
    required this.isVideo,
    this.name,
    this.detail,
    this.album,
    this.picture,
    this.length,
  });

  /// Another one for every entry of the queue, also when the same song is in it twice.
  final String id;

  /// Not music or an audiobook.
  final bool isVideo;

  /// Null when nobody is to know, because the person watches without a note. A device that has to write something
  /// writes the name of the app.
  final String? name;

  /// The series and the number of an episode, or whose song it is.
  final String? detail;
  final String? album;

  /// The file as the server sent it, a JPEG or a PNG. It comes a moment after the rest. Never an address: that would
  /// tell other programs where the server is, and a Mac takes none.
  final Uint8List? picture;

  /// Null for what has no end yet, such as a channel, and until it is known.
  final Duration? length;

  @override
  bool operator ==(Object other) => other is PlayingTitle && other._facts == _facts;

  @override
  int get hashCode => _facts.hashCode;

  Object get _facts => (id, isVideo, name, detail, album, picture, length);
}

/// One title of the queue, for a device that shows all of it.
class QueuedTitle {
  const QueuedTitle({required this.id, required this.name, this.detail, this.length, this.picture});

  /// The same as [PlayingTitle.id] once it plays.
  final String id;
  final String name;

  /// Whose it is.
  final String? detail;
  final Duration? length;

  /// Where on the server its picture is. The device must not pass that on either.
  final Artwork? picture;
}

/// How loud another device is, from 0 to 100, and whether it is silent all the same.
typedef OtherLoudness = ({int level, bool isMuted});

enum PlayingStatus {
  playing,

  /// Meant to play, but it still loads or is on its way to another place.
  waiting,
  paused,
}

/// Everything a device has to know to show and offer the right thing.
class NowPlaying {
  const NowPlaying({
    required this.title,
    required this.status,
    required this.position,
    required this.skipBack,
    required this.skipForward,
    this.speed = 1,
    this.speeds = const [1],
    this.hasNext = false,
    this.hasPrevious = false,
    this.canSeek = false,
    this.volume = 1,
    this.isFavorite,
    this.isShuffled,
    this.repeat,
    this.awaitsServer = false,
    this.awaitsSound = false,
    this.queue = const [],
    this.isElsewhere = false,
    this.loudness,
  });

  final PlayingTitle title;
  final PlayingStatus status;

  /// Where it was when this was told. While [PlayingStatus.playing] it goes on from there by [speed], and the device
  /// counts that itself. Otherwise it stands still.
  final Duration position;
  final double speed;

  /// Those to choose from, which is just the one where nothing can be chosen.
  final List<double> speeds;
  final bool hasNext;
  final bool hasPrevious;

  /// Whether it can go to another place, by a [ControlSkip] or a [ControlSeek].
  final bool canSeek;

  /// How far the buttons for that go, for a device that says only that one was pressed.
  final Duration skipBack;
  final Duration skipForward;

  /// How loud this app plays, from 0 to 1. Not all devices ask, as most have one volume for everything.
  final double volume;

  /// Null for what has no heart to press, such as a film.
  final bool? isFavorite;

  /// Null where there is nothing to mix.
  final bool? isShuffled;

  /// Null where nobody repeats anything.
  final RepeatMode? repeat;

  /// Whether it is [PlayingStatus.paused] only because the server is out of reach, and goes on by itself once that is
  /// back. A device that falls asleep before that would never hear of it.
  final bool awaitsServer;

  /// The same for a sound that the device has taken away for a while, such as for a call.
  final bool awaitsSound;

  /// Of music and audiobooks, where [MediaControls.showsQueue]. It is the same list for as long as nothing in it changes.
  final List<QueuedTitle> queue;

  /// Whether another device plays it, see [MediaControls.showsOthers]. There is no sound here to look after then.
  final bool isElsewhere;

  /// Of the other device, which the keys for loudness of this one are for then. Null where it cannot be changed from here.
  final OtherLoudness? loudness;

  /// Whether there is nothing new in it but the place.
  bool isLike(NowPlaying other) => other._facts == _facts;

  Object get _facts => (
    (title, status, speed, speeds, hasNext, hasPrevious, canSeek, skipBack, skipForward, volume),
    (isFavorite, isShuffled, repeat, awaitsServer, awaitsSound, queue, isElsewhere, loudness),
  );
}

/// Something that someone asked for outside of this app.
sealed class ControlRequest {
  const ControlRequest();
}

enum ControlButton {
  play,
  pause,
  playPause,
  stop,
  next,
  previous,

  /// Makes the song a favourite, or no longer one.
  favorite,

  /// Mixes what is still to come, or puts it back in order.
  shuffle,

  /// Repeats the queue, then the song, then nothing.
  repeat,
}

class ControlPress extends ControlRequest {
  const ControlPress(this.button);

  final ControlButton button;
}

/// Goes on from another place, back when [by] is negative.
class ControlSkip extends ControlRequest {
  const ControlSkip(this.by);

  final Duration by;
}

class ControlSeek extends ControlRequest {
  const ControlSeek(this.to);

  final Duration to;
}

/// Goes to the title of the queue with this [id].
class ControlEntry extends ControlRequest {
  const ControlEntry(this.id);

  final String id;
}

class ControlSpeed extends ControlRequest {
  const ControlSpeed(this.speed);

  final double speed;
}

/// From 0 to 1.
class ControlVolume extends ControlRequest {
  const ControlVolume(this.volume);

  final double volume;
}

/// One step louder or quieter.
class ControlVolumeStep extends ControlRequest {
  const ControlVolumeStep({required this.isLouder});

  final bool isLouder;
}

class ControlMute extends ControlRequest {
  const ControlMute({required this.isMuted});

  final bool isMuted;
}

/// Where a device shows what plays in any of its apps, and has buttons for it: the lock screen, the panel of a desktop,
/// the keys of a keyboard or of headphones.
abstract interface class MediaControls {
  /// What someone pressed there.
  Stream<ControlRequest> get requests;

  /// Whether the queue has a place there as well, as in a car.
  bool get showsQueue;

  /// Whether what plays on another device that was chosen here is shown as well, as on a phone that lies beside the sofa.
  /// It goes on out of sight then.
  bool get showsOthers;

  /// Takes the place of what was shown before. Told once and again only when something changes that the device cannot
  /// know. Null when nothing plays any more, and then nothing of it may stay behind.
  Future<void> show(NowPlaying? playing);
}
