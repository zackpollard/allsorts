import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/avatar.dart';
import '../components/observe.dart';
import '../components/pressable.dart';
import '../components/room.dart';
import '../components/session_host.dart';
import '../components/under_top.dart';
import '../components/way_back.dart';
import '../constants.dart';
import '../i18n.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../platform/platform.dart';
import '../scope.dart';
import '../theme.dart';
import 'music/music_sign.dart';
import 'music/music_strip.dart';
import 'people_screen.dart';
import 'unnoted.dart';

/// Room for the corner on a screen that has something else there. Takes none while the corner is empty.
class CornerSpace extends StatelessWidget {
  /// Beside a row at the top of the screen.
  const CornerSpace.beside({super.key}) : _isBeside = true, _isBelow = false;

  /// Beside the title of a page. That is below the corner where it has a line of its own, see [Room.hasLine].
  const CornerSpace.besideTitle({super.key}) : _isBeside = true, _isBelow = true;

  /// Above a list that starts where the title of its page does, which leaves some room of its own.
  const CornerSpace.above({super.key}) : _isBeside = false, _isBelow = true;

  final bool _isBeside;

  /// Whether it is below that line.
  final bool _isBelow;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.maybeOf(context);
    final room = Room.of(context);
    if (session == null || _isBelow && room.hasLine) {
      return const SizedBox.shrink();
    }

    final platform = ServicesScope.of(context).platform;
    final hasPerson = context.findAncestorWidgetOfExactType<ScreenCorner>()?.hasPerson ?? false;
    return ObserveAll(
      [session.music.song, session.player.isUnnoted, platform.atHand],
      builder: (context) {
        final widths = [
          if (session.music.song.value != null && !WithMusicStrip.isUsedOn(room, platform)) MusicSign.width,
          if (hasPerson && session.player.isUnnoted.value) UnnotedSign.size,
          if (hasPerson) _Person.width,
        ];
        return switch (widths) {
          [] => const SizedBox.shrink(),
          _ when _isBeside => SizedBox(width: widths.fold(0, (sum, width) => sum! + width + ScreenCorner._gap)),
          _ => const SizedBox(height: 40),
        };
      },
    );
  }
}

/// A screen with what stays within reach everywhere in its corner: the music that plays, and the way to other people.
/// Up from the top of the screen leads to it.
class ScreenCorner extends StatefulWidget {
  const ScreenCorner({super.key, required this.child, required this.hasPerson});

  static const _gap = 12.0;

  static double _topIn(Room room) => room.isAmple ? 22 : Room.lineTop;

  final Widget child;
  final bool hasPerson;

  /// Moves the remote to the corner. Returns whether there is anything.
  static bool enter(BuildContext context) => context.findAncestorStateOfType<_ScreenCornerState>()?._enter() ?? false;

  @override
  State<ScreenCorner> createState() => _ScreenCornerState();
}

class _ScreenCornerState extends State<ScreenCorner> {
  /// Null before someone has signed in.
  late final Session? _session = SessionScope.maybeOf(context);
  late final MusicPlayer? _music = _session?.music;
  late final ClientPlatform _platform = ServicesScope.of(context).platform;
  late final List<void Function()> _stops;
  final _node = FocusNode();
  final _screenNode = FocusNode();
  late Room _room;
  bool _hasFocus = false;
  bool _isOnPerson = false;

  /// Whether a list has scrolled under the corner and taken it along.
  bool _isGone = false;

  /// Whether the music that plays stands elsewhere on the page, where a thumb gets at it.
  bool get _hasStrip => WithMusicStrip.isUsedOn(_room, _platform);

  bool get _hasSign => _music?.song.value != null && !_hasStrip;

  @override
  void initState() {
    super.initState();
    _stops = [
      ?_music?.song.listen(_onSong),
      ?_music?.isFetching.listen((_) => setState(() {})),
      ?_session?.player.isUnnoted.listen((_) => setState(() {})),
      _platform.atHand.listen((_) => setState(_leaveSign)),
    ];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _room = Room.of(context);
    _leaveSign();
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

  /// Where the sign has gone, only the person is left to be on.
  void _leaveSign() => _isOnPerson = _isOnPerson || _hasStrip;

  void _onSong(BaseItemDto? song) {
    final isSignGone = song == null && !_isOnPerson;
    if (isSignGone) {
      _leave();
    }
    // A sign that goes away is not told that it lost the remote.
    setState(() => _hasFocus = _hasFocus && !isSignGone);
  }

  bool _enter() {
    if (!_hasSign && !widget.hasPerson) {
      return false;
    }

    _isOnPerson = !_hasSign;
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
      case RemoteKey.left when _isOnPerson && _hasSign:
        setState(() => _isOnPerson = false);
      case RemoteKey.right when widget.hasPerson:
        setState(() => _isOnPerson = true);
      case RemoteKey.down || RemoteKey.left:
        _leave();
      case RemoteKey.select:
        if (!press.isRepeat) {
          _isOnPerson ? _openPeople() : SessionHost.showMusic(context);
        }
      case _:
        return false;
    }
    return true;
  }

  bool _onTab(TabPress press) {
    final stops = [if (_hasSign) false, if (widget.hasPerson) true];
    final next = press.from(stops.indexOf(_isOnPerson), count: stops.length);
    if (next != null) {
      _point(isPerson: stops[next]);
    }
    return next != null;
  }

  void _point({required bool isPerson}) {
    if (isPerson != _isOnPerson) {
      setState(() => _isOnPerson = isPerson);
    }
  }

  void _openPeople() => unawaited(openPersonMenu(context));

  @override
  Widget build(BuildContext context) {
    final music = _music;
    if (music == null) {
      return widget.child;
    }

    final song = music.song.value;
    final isFetching = music.isFetching.value;
    return BackForKeys(
      isKept: _hasFocus,
      onBack: _leave,
      child: Stack(
        fit: StackFit.expand,
        children: [
          UnderTop(
            top: ScreenCorner._topIn(_room),
            height: Sizes.corner,
            onChange: (isUnder) => setState(() => _isGone = isUnder),
            child: RemoteArea(focusNode: _screenNode, canFocus: false, onPress: _onScreenPress, child: widget.child),
          ),
          PositionedDirectional(
            top: ScreenCorner._topIn(_room),
            end: Room.marginsOf(context, inset: 16).end,
            child: AnimatedOpacity(
              key: const ValueKey('corner'),
              opacity: _isGone && !_hasFocus ? 0 : 1,
              duration: scrollDuration,
              child: RemoteArea(
                focusNode: _node,
                canFocus: _hasSign || widget.hasPerson,
                onPress: _onPress,
                onTab: _onTab,
                onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
                child: Row(
                  spacing: ScreenCorner._gap,
                  children: [
                    if ((song != null || isFetching) && !_hasStrip)
                      Pressable(
                        onHighlight: ({required isPointed}) => isPointed ? _point(isPerson: false) : null,
                        onPress: song == null ? null : () => SessionHost.showMusic(context),
                        child: MusicSign(song: song, isFetching: isFetching, isFocused: _hasFocus && !_isOnPerson),
                      ),
                    if (widget.hasPerson && _session!.player.isUnnoted.value) const UnnotedSign(),
                    if (widget.hasPerson)
                      Pressable(
                        onHighlight: ({required isPointed}) => isPointed ? _point(isPerson: true) : null,
                        onPress: _openPeople,
                        child: _Person(isFocused: _hasFocus && _isOnPerson),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({required this.isFocused});

  static const width = 56.0;

  final bool isFocused;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: t('switch_person'),
    child: Container(
      width: width,
      height: Sizes.corner,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isFocused ? Palette.focus : Palette.clear,
        borderRadius: BorderRadius.circular(Sizes.radius),
      ),
      child: const OwnAvatar(size: 30),
    ),
  );
}
