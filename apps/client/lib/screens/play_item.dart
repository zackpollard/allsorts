import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/toasts.dart';
import '../i18n.dart';
import '../input/hands.dart';
import '../scope.dart';
import 'attempt.dart';
import 'books/book_screen.dart';
import 'live_tv/live_tv_actions.dart';
import 'requests/request_actions.dart';

/// Whether there is anything to play in it, for someone who may.
bool canPlayItem(BuildContext context, BaseItemDto item) =>
    item.canPlay && SessionScope.of(context).profile.canPlayMedia;

/// What a button says that plays an [episode] on the page of what it is part of. Null for one without a number.
String? describePlaying(BaseItemDto episode, {required bool isResuming}) => switch (episode.episodeCode) {
  null => null,
  final code => t(isResuming ? 'resume_episode' : 'play_episode', {'episode': code}),
};

/// Plays an item, or what it holds, from where it was left.
Future<void> playItem(BuildContext context, BaseItemDto item) {
  final session = SessionScope.of(context);
  notePlaylist(context, item);
  if (item.isMusic) {
    return session.music.play(item);
  }

  return item.isHolder
      ? playLineup(context, session.lineups.of(item))
      : session.player.play(item, from: session.player.getResumePoint(item, item.resumePosition));
}

/// For the play key on something highlighted. What plays already, here or on the device chosen, keeps the key to itself,
/// except that it leads from one channel to another. Returns whether it was used.
bool playWithKey(BuildContext context, BaseItemDto item) {
  final Session(:isAnythingOn, :player, :watch, :devices) = SessionScope.of(context);
  if (!isAnythingOn) {
    return _play(context, item);
  }

  final channel = switch (devices.playing) {
    final RemotePlayer other when player.isIdle => other.isChannel ? other.item : null,
    _ => watch.channel.value,
  };
  return channel != null && channel.id != item.id && playBroadcast(context, item);
}

/// What pressing the picture of [item] does, on a card where the name opens the page. Null when there is nothing to play,
/// and across the room, where a remote presses the whole card.
VoidCallback? pressToPlay(BuildContext context, BaseItemDto item) {
  final canPlay = canPlayItem(context, item) || isBroadcastOn(context, item);
  return Hands.near(context) != null && canPlay ? () => _play(context, item) : null;
}

bool _play(BuildContext context, BaseItemDto item) {
  if (item.isOutside) {
    return playOutside(context, item);
  }

  if (canReadItem(context, item)) {
    openBook(context, item);
    return true;
  }

  if (playBroadcast(context, item)) {
    return true;
  }

  if (!canPlayItem(context, item)) {
    return false;
  }

  unawaited(playItem(context, item));
  return true;
}

/// The lists of a car begin with the playlists that were started last, and no server says which those were.
void notePlaylist(BuildContext context, BaseItemDto item) {
  if (item.type == BaseItemKind.playlist && ServicesScope.of(context).platform.systemPlayer != null) {
    unawaited(SessionScope.of(context).memory.notePlaylist(item));
  }
}

Future<void> shuffleItem(BuildContext context, BaseItemDto item) {
  final session = SessionScope.of(context);
  notePlaylist(context, item);
  return item.isMusic
      ? session.music.play(item, isShuffled: true)
      : playLineup(context, session.lineups.shuffled(item));
}

/// Plays a lineup once the server has said what is in it, unless someone went elsewhere or chose something else
/// meanwhile.
Future<void> playLineup(BuildContext context, Future<Lineup> request) async {
  final player = SessionScope.of(context).player;
  final toasts = ServicesScope.of(context).toasts;
  final page = ModalRoute.of(context);
  final asked = player.ask();
  await attempt(context, () async {
    final lineup = await request;
    if (asked != player.asked.value || !(page?.isCurrent ?? true)) {
      return;
    }

    final Lineup(:items, :start, :from) = lineup;
    return items.isEmpty
        ? toasts.show(Toast(t('nothing_to_play')))
        : await player.playAll(items, start: start, from: player.getResumePoint(items[start], from));
  });
}

/// Opens the trailer of an item on YouTube, for one that the server does not have. Null when there is none, or nothing
/// to open it with.
VoidCallback? trailerElsewhere(BuildContext context, BaseItemDto item) {
  final services = ServicesScope.of(context);
  return switch ((services.platform.otherApps, item.youTubeTrailer)) {
    (final OtherApps apps, final YouTubeVideo trailer) => () => unawaited(_openTrailer(services, apps, trailer)),
    _ => null,
  };
}

Future<void> _openTrailer(Services services, OtherApps apps, YouTubeVideo trailer) async {
  final Services(:accounts, :toasts) = services..accounts.sendAway();
  if (!await apps.open(trailer.page)) {
    accounts.keepHere();
    toasts.show(Toast(t('trailer_failed', {'address': trailer.shortAddress}), subject: 'trailer'));
  }
}
