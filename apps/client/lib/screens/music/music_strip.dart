import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/lower_edge.dart';
import '../../components/observe.dart';
import '../../components/playing_strip.dart';
import '../../components/room.dart';
import '../../components/session_host.dart';
import '../../components/spinner.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../remote/device_strip.dart';
import 'cover.dart';
import 'now_playing_screen.dart';

/// A page with the music that plays at its lower edge, or else with a TV that can be controlled from here, where a thumb
/// gets at it. Everywhere else a small sign of the music is in the corner, see `ScreenCorner`.
class WithMusicStrip extends StatelessWidget {
  const WithMusicStrip({super.key, this.places, required this.child});

  /// See [LowerEdge.places].
  final Widget? places;
  final Widget child;

  /// Goes by [ClientPlatform.atHand] as well, which can change.
  static bool isUsedOn(Room room, ClientPlatform platform) =>
      platform.isNear && (room.isNarrow || platform.atHand.value.touch);

  @override
  Widget build(BuildContext context) {
    final platform = ServicesScope.of(context).platform;
    final session = SessionScope.maybeOf(context);
    if (session == null || !platform.isNear) {
      return child;
    }

    final Session(:music, :devices) = session;
    return ObserveAll(
      [music.song, music.isFetching, devices.current, devices.elsewhere.remote, platform.atHand],
      builder: (context) => LowerEdge(
        places: places,
        strip: isUsedOn(Room.of(context), platform)
            ? switch (devices.controlled) {
                // What plays here comes first.
                _ when music.song.value != null || music.isFetching.value => const MusicStrip(),
                final RemotePlayer remote => DeviceStrip(key: ObjectKey(remote), remote: remote),
                null => null,
              }
            : null,
        child: child,
      ),
    );
  }
}

/// The song that plays, or that is on its way.
class MusicStrip extends StatefulWidget {
  const MusicStrip({super.key});

  @override
  State<MusicStrip> createState() => _MusicStripState();
}

class _MusicStripState extends State<MusicStrip> {
  late final Session _session = SessionScope.of(context);
  late final _scrubber = Scrubber(player: _session.player, profile: _session.profile);

  @override
  Widget build(BuildContext context) {
    final Session(:music, :player) = _session;
    return ObserveAll(
      [music.song, music.isFetching, player.state, player.playback.state, player.queue.state],
      builder: (context) => switch (music.song.value) {
        final BaseItemDto song when song.isSong => _buildSong(context, song, text: song.playedLine),
        final BaseItemDto book => ObserveWhat(
          [player.playback.position, player.chapters, _scrubber.target],
          read: () => (text: _describeBook(player, book), hasPartAfter: _scrubber.hasPartAfter),
          builder: (context, now) => _buildSong(context, book, text: now.text),
        ),
        null => PlayingStrip(
          picture: const Center(child: Spinner(size: 24)),
          title: t('music_loading'),
          onOpen: null,
        ),
      },
    );
  }

  /// Whoever listens to a book for days wants to know how far they are.
  static String _describeBook(QueuePlayer player, BaseItemDto book) {
    final left = player.playback.state.value.duration - player.playback.position.value;
    return [
      player.chapter?.name ?? book.playedLine,
      if (left > Duration.zero) formatLeft(left),
    ].where((part) => part.isNotEmpty).join(' · ');
  }

  Widget _buildSong(BuildContext context, BaseItemDto song, {required String text}) {
    final Session(:music, :player) = _session;
    final isPaused = player.playback.state.value.phase == PlaybackPhase.paused || music.hasFailed;
    return PlayingStrip(
      picture: music.isFetching.value
          ? const Center(child: Spinner(size: 24))
          : Cover(item: song, size: PlayingStrip.pictureSize),
      title: song.name ?? '',
      text: music.hasFailed ? describeMusicFailure(_session) : text,
      progress: _Progress(player: player, scrubber: _scrubber),
      onOpen: () => SessionHost.showMusic(context),
      actions: [
        if (!Room.of(context).isTight && (song.isSong || _scrubber.hasParts))
          StripAction(
            label: t(song.isSong ? 'previous_song' : 'previous'),
            icon: AppIcons.previous,
            onSelect: song.isSong ? () => unawaited(player.previous()) : () => _scrubber.moveToPart(-1),
          ),
        StripAction(
          label: t(isPaused ? 'play' : 'pause'),
          icon: isPaused ? AppIcons.play : AppIcons.pause,
          onSelect: () => unawaited(music.togglePause()),
        ),
        StripAction(
          label: t(song.isSong ? 'next_song' : 'next'),
          icon: AppIcons.next,
          onSelect: switch (song.isSong) {
            true when player.queue.state.value.after != null => () => unawaited(player.next()),
            false when _scrubber.hasPartAfter => () => _scrubber.moveToPart(1),
            _ => null,
          },
        ),
      ],
    );
  }
}

/// Moves twice a second, and nothing else is drawn again for it.
class _Progress extends StatelessWidget {
  const _Progress({required this.player, required this.scrubber});

  final QueuePlayer player;
  final Scrubber scrubber;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ObserveAll(
      [player.playback.position, player.playback.state, scrubber.target],
      builder: (_) => StripProgress(
        TimelineSpan(
          end: player.playback.state.value.duration,
        ).shareOf(scrubber.target.value ?? player.playback.position.value),
      ),
    ),
  );
}
