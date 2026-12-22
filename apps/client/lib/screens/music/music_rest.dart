import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../constants.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'cover.dart';
import 'lyrics_panel.dart';

/// What is playing, small on black and somewhere else every half minute, so that nothing burns in
/// while music plays all evening. Whoever sings along still sees the words.
class MusicRest extends StatefulWidget {
  const MusicRest({super.key});

  @override
  State<MusicRest> createState() => _MusicRestState();
}

class _MusicRestState extends State<MusicRest> {
  static const _margin = 0.85;

  late final Session _session = SessionScope.of(context);
  final _random = Random();
  late final Timer _mover;
  late Alignment _place = _anywhere();

  @override
  void initState() {
    super.initState();
    _mover = Timer.periodic(restStep, (_) => setState(() => _place = _anywhere()));
  }

  @override
  void dispose() {
    _mover.cancel();
    super.dispose();
  }

  Alignment _anywhere() => Alignment(_along(), _along());

  double _along() => (_random.nextDouble() * 2 - 1) * _margin;

  @override
  Widget build(BuildContext context) => Observe(
    _session.music.song,
    builder: (context, song) => song == null
        ? const SizedBox.expand()
        : AnimatedSwitcher(
            duration: screensaverFade,
            child: Align(key: ValueKey(_place), alignment: _place, child: _Playing(song)),
          ),
  );
}

class _Playing extends StatelessWidget {
  const _Playing(this.song);

  static const _coverSize = 180.0;

  final BaseItemDto song;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return SizedBox(
      width: 620,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 26,
        children: [
          Row(
            spacing: 26,
            children: [
              Cover(item: song, size: _coverSize),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Text(song.name ?? '', style: TextStyles.title, maxLines: 3, overflow: TextOverflow.ellipsis),
                    Text(
                      song.artistLine,
                      style: TextStyles.heading.copyWith(color: Palette.textMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (session.preferences.isShowingLyrics.value)
            Observe(
              session.music.lyrics,
              builder: (context, lyrics) => lyrics == null || !lyrics.isTimed
                  ? const SizedBox.shrink()
                  : _Words(key: ObjectKey(lyrics), lyrics: lyrics),
            ),
        ],
      ),
    );
  }
}

/// The line being sung.
class _Words extends StatefulWidget {
  const _Words({super.key, required this.lyrics});

  final Lyrics lyrics;

  @override
  State<_Words> createState() => _WordsState();
}

class _WordsState extends State<_Words> {
  /// Room for a line that breaks, so that what is above stays in place.
  static const _height = 80.0;

  late final _clock = LyricsClock(playback: SessionScope.of(context).player.playback, lyrics: widget.lyrics);

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _height,
    child: ListenableBuilder(
      listenable: _clock,
      builder: (context, _) => Text(
        _clock.index < 0 ? '' : widget.lyrics.verses[_clock.index].text,
        style: TextStyles.title.copyWith(fontWeight: FontWeight.w500),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    ),
  );
}
