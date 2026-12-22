import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../components/session_host.dart';
import '../../components/spinner.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'cover.dart';

/// Room for the sign on a screen that has something else in that corner. Takes none while nothing plays.
class MusicSignSpace extends StatelessWidget {
  /// Beside a row at the top of the screen.
  const MusicSignSpace.beside({super.key}) : _size = const Size(_width, 0);

  /// Above a list that starts at the top of the screen, which leaves some room of its own.
  const MusicSignSpace.above({super.key}) : _size = const Size(0, 40);

  static const _width = 272.0;

  final Size _size;

  @override
  Widget build(BuildContext context) => switch (SessionScope.maybeOf(context)?.music.song) {
    null => const SizedBox.shrink(),
    final playing => Observe(
      playing,
      builder: (context, song) => song == null ? const SizedBox.shrink() : SizedBox.fromSize(size: _size),
    ),
  };
}

/// A screen with a small sign of what is playing in its corner. Up from the top of the screen leads to it.
class MusicSignArea extends StatefulWidget {
  const MusicSignArea({super.key, required this.child});

  final Widget child;

  /// Moves the remote to the sign. Returns whether there is one.
  static bool enter(BuildContext context) => context.findAncestorStateOfType<_MusicSignAreaState>()?._enter() ?? false;

  @override
  State<MusicSignArea> createState() => _MusicSignAreaState();
}

class _MusicSignAreaState extends State<MusicSignArea> {
  /// Null before someone has signed in.
  late final MusicPlayer? _music = SessionScope.maybeOf(context)?.music;
  late final List<void Function()> _stops;
  final _node = FocusNode();
  final _screenNode = FocusNode();
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    _stops = [?_music?.song.listen(_onSong), ?_music?.isFetching.listen((_) => setState(() {}))];
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _node.dispose();
    _screenNode.dispose();
    super.dispose();
  }

  void _onSong(BaseItemDto? song) {
    if (song == null) {
      _leave();
    }
    // A sign that goes away is not told that it lost the remote.
    setState(() => _hasFocus = _hasFocus && song != null);
  }

  bool _enter() {
    if (_music?.song.value == null) {
      return false;
    }

    _node.requestFocus();
    return true;
  }

  /// Back to where the remote was. That may be gone, as an error is once the page has loaded after all.
  void _leave() {
    // Whatever else on the screen keeps Back to itself gets here too.
    if (!_hasFocus) {
      return;
    }

    final scope = _node.enclosingScope!;
    _node.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    if (scope.focusedChild == null) {
      _screenNode.traversalDescendants.firstOrNull?.requestFocus();
    }
  }

  bool _onScreenPress(RemotePress press) =>
      // Whoever holds the key to get to the top of a list wants to stop there.
      press.key == RemoteKey.up && !press.isRepeat && !_hasFocus && _enter();

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.down || RemoteKey.left:
        _leave();
      case RemoteKey.select:
        if (!press.isRepeat) {
          SessionHost.showMusic(context);
        }
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final music = _music;
    if (music == null) {
      return widget.child;
    }

    final song = music.song.value;
    final isFetching = music.isFetching.value;
    return PopScope(
      canPop: !_hasFocus,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : _leave(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          RemoteArea(focusNode: _screenNode, canFocus: false, onPress: _onScreenPress, child: widget.child),
          PositionedDirectional(
            top: 22,
            end: Sizes.gutter - 16,
            child: song == null && !isFetching
                ? const SizedBox.shrink()
                : RemoteArea(
                    focusNode: _node,
                    canFocus: song != null,
                    onPress: _onPress,
                    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
                    child: GestureDetector(
                      onTap: song == null ? null : () => SessionHost.showMusic(context),
                      child: _Sign(song: song, isFetching: isFetching, isFocused: _hasFocus),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Sign extends StatelessWidget {
  const _Sign({required this.song, required this.isFetching, required this.isFocused});

  static const _coverSize = 36.0;

  final BaseItemDto? song;
  final bool isFetching;
  final bool isFocused;

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : Palette.text;
    final faint = isFocused ? Palette.surfaceRaised : Palette.textMuted;
    return Semantics(
      button: song != null,
      child: Container(
        width: MusicSignSpace._width - 12,
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : Palette.surface,
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: Row(
          spacing: 11,
          children: [
            if (song case final BaseItemDto song) Cover(item: song, size: _coverSize) else const SizedBox(width: 6),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _line(song?.name ?? t('music_loading'), TextStyles.small.copyWith(color: color)),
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
