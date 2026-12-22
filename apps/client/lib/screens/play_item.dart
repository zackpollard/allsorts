import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/notice.dart';
import '../i18n.dart';
import '../scope.dart';
import 'attempt.dart';
import 'live_tv/live_tv_actions.dart';

/// Whether there is anything to play in it, for someone who may.
bool canPlayItem(BuildContext context, BaseItemDto item) =>
    item.canPlay && SessionScope.of(context).profile.canPlayMedia;

/// Plays an item, or what it holds, from where it was left.
Future<void> playItem(BuildContext context, BaseItemDto item) {
  final session = SessionScope.of(context);
  return item.isHolder
      ? playLineup(context, session.lineups.of(item))
      : session.player.play(item, from: item.resumePosition);
}

/// For the play key on something highlighted. While music plays, the key belongs to that. Returns whether
/// it was used.
bool playWithKey(BuildContext context, BaseItemDto item) {
  if (!SessionScope.of(context).player.isIdle) {
    return false;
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

Future<void> shuffleItem(BuildContext context, BaseItemDto item) =>
    playLineup(context, SessionScope.of(context).lineups.shuffled(item));

/// Plays a lineup once the server has said what is in it.
Future<void> playLineup(BuildContext context, Future<Lineup> request) async {
  final player = SessionScope.of(context).player;
  final navigator = Navigator.of(context);
  await attempt(context, () async {
    final lineup = await request;
    if (lineup.items.isNotEmpty) {
      return player.playAll(lineup.items, start: lineup.start, from: lineup.from);
    }

    if (navigator.mounted) {
      showNotice(navigator.context, t('nothing_to_play'));
    }
  });
}
