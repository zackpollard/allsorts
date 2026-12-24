import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../components/room.dart';
import '../../components/spinner.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'cover.dart';

/// A small sign of what is playing, for the corner of a screen. Only the picture of it where that is narrow.
class MusicSign extends StatelessWidget {
  const MusicSign({super.key, required this.song, required this.isFetching, required this.isFocused});

  static const _coverSize = 36.0;

  final BaseItemDto? song;
  final bool isFetching;
  final bool isFocused;

  static double widthIn(Room room) => room.isNarrow ? 56 : 260;

  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    final title = song?.name ?? t('music_loading');
    final color = isFocused ? Palette.onFocus : Palette.text;
    final faint = isFocused ? Palette.surfaceRaised : Palette.textMuted;
    return Semantics(
      button: song != null,
      label: room.isNarrow ? title : null,
      child: Container(
        width: widthIn(room),
        height: Sizes.corner,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : (room.isNarrow ? Palette.clear : Palette.surface),
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: room.isNarrow
            ? _buildPicture()
            : Row(
                spacing: 11,
                children: [
                  if (song case final BaseItemDto song)
                    Cover(item: song, size: _coverSize)
                  else
                    const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _line(title, TextStyles.small.copyWith(color: color)),
                        if (song?.artistLine case final String artist when artist.isNotEmpty)
                          _line(artist, TextStyles.small.copyWith(fontSize: 13, color: faint)),
                      ],
                    ),
                  ),
                  if (isFetching) const Spinner(size: 20) else if (song != null) _State(color: faint),
                  const SizedBox(width: 2),
                ],
              ),
      ),
    );
  }

  Widget _buildPicture() => Stack(
    alignment: Alignment.center,
    children: [
      if (song case final BaseItemDto song) Cover(item: song, size: _coverSize),
      if (isFetching) const Spinner(size: 20),
    ],
  );

  Widget _line(String text, TextStyle style) => Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);
}

/// Whether the music is on, without anything moving while someone looks for a film.
class _State extends StatelessWidget {
  const _State({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final Session(:player, :music) = SessionScope.of(context);
    return Observe(
      player.state,
      builder: (context, _) => Observe(
        player.playback.state,
        builder: (context, state) => Icon(
          music.hasFailed
              ? AppIcons.error
              : state.phase == PlaybackPhase.paused
              ? AppIcons.pause
              : AppIcons.playing,
          size: 20,
          color: color,
        ),
      ),
    );
  }
}
