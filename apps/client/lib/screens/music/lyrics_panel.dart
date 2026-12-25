import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/highlight_scroll.dart';
import '../../components/pressable.dart';
import '../../constants.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../theme.dart';

/// Tells when another line or word of a song is sung.
///
/// The player says where it is only about twice a second, which is too seldom to sing along with, so
/// a timer waits for the exact moment in between.
class LyricsClock extends ChangeNotifier {
  LyricsClock({required Playback playback, required this.lyrics}) : _playback = playback {
    _stops = [_playback.position.listen((_) => _follow()), _playback.state.listen((_) => _follow())];
    _follow();
  }

  /// The player's position trembles a little around the time that has really passed.
  static const _tremor = Duration(milliseconds: 700);

  final Playback _playback;
  final Lyrics lyrics;
  late final List<void Function()> _stops;
  Timer? _next;

  Duration get position => _position;
  Duration _position = Duration.zero;

  /// The verse being sung, or -1 before the first one.
  int get index => lyrics.indexAt(_position);

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _next?.cancel();
    super.dispose();
  }

  void _follow() {
    final real = _playback.position.value;
    final isTremor = real < _position && _position - real < _tremor;
    _moveTo(isTremor ? _position : real);
  }

  void _moveTo(Duration position) {
    final last = lyrics.changeAfter(_position);
    final hasChanged = position < _position || (last != null && last <= position);
    _position = position;
    _next?.cancel();
    final next = lyrics.changeAfter(position);
    if (next != null && _playback.state.value.phase == PlaybackPhase.playing) {
      _next = Timer(next - position, () => _moveTo(next));
    }
    if (hasChanged) {
      notifyListeners();
    }
  }
}

/// The words of a song. Timed ones follow it, until someone moves through them.
class LyricsPanel extends StatefulWidget {
  const LyricsPanel({
    super.key,
    required this.lyrics,
    required this.player,
    required this.focusNode,
    required this.onLeave,
  });

  final Lyrics lyrics;
  final QueuePlayer player;
  final FocusNode focusNode;

  /// Called when the remote wants to go back to the buttons.
  final VoidCallback onLeave;

  @override
  State<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<LyricsPanel> {
  /// Around a verse. One line of it is as high as a finger needs.
  late final _inset = EdgeInsets.symmetric(horizontal: 18, vertical: Hands.canTouch(context) ? 11 : 9);

  /// Where the verse being sung stays, as a part of the height.
  static const _eyeLine = 0.4;

  /// How much of the panel one press moves words without times.
  static const _readStep = 0.4;

  late final _clock = LyricsClock(playback: widget.player.playback, lyrics: widget.lyrics);
  late final _scroll = ListScroll(onHand: Hands.follow(context, _onHand));
  Timer? _return;

  /// What [_tops] were measured for. 0 when that has to be done again.
  double _width = 0;

  /// With the typeface, because the verses are measured by hand.
  late TextStyle _style;
  late TextScaler _scaler;

  /// The top of each verse, and the end of the last.
  List<double> _tops = const [0];

  /// The verse at the top of words without times. It stays the same when they are measured again, also while so many
  /// fit that it cannot be at the top.
  int _first = 0;

  /// How far the words were scrolled for it. Anywhere else means that someone has moved on.
  double _firstOffset = 0;

  /// The verse someone moved to. Null while following the song.
  int? _chosen;

  /// How far the wheel has scrolled timed words. Null while they are where [_highlighted] is.
  double? _turned;
  bool _hasFocus = false;

  List<LyricVerse> get _verses => widget.lyrics.verses;

  bool get _isTimed => widget.lyrics.isTimed;

  /// Whether there is anything the remote can do here. Words without times only move when they are too long.
  bool _canUse(double height) => _isTimed || _tops.last > height;

  int get _highlighted => _chosen ?? _clock.index.clamp(0, _verses.length - 1);

  @override
  void initState() {
    super.initState();
    _clock.addListener(_onSung);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _style = DefaultTextStyle.of(context).style.merge(TextStyles.title.copyWith(fontSize: 28));
    _scaler = MediaQuery.textScalerOf(context);
    _width = 0;
  }

  @override
  void dispose() {
    _return?.cancel();
    _clock.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSung() {
    setState(() {});
    if (_chosen == null) {
      _reveal();
    }
  }

  void _onFocusChange(bool hasFocus) {
    _return?.cancel();
    setState(() {
      _hasFocus = hasFocus;
      _chosen = null;
    });
    if (_isTimed) {
      _reveal();
    }
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _isTimed && _highlighted > 0:
        _choose(_highlighted - 1);
      case RemoteKey.down when _isTimed && _highlighted < _verses.length - 1:
        _choose(_highlighted + 1);
      case RemoteKey.up when !_isTimed:
        _read(-1);
      case RemoteKey.down when !_isTimed && _scroll.position.extentAfter > 0:
        _read(1);
      case RemoteKey.up:
        break;
      case RemoteKey.down || RemoteKey.left:
        if (!press.isRepeat) {
          widget.onLeave();
        }
      case RemoteKey.select when _isTimed:
        if (!press.isRepeat) {
          _sing();
        }
      case _:
        return false;
    }
    return true;
  }

  void _choose(int index) {
    _followLater();
    setState(() => _chosen = index);
    _reveal();
  }

  /// The arrows go on from what is on the screen now.
  void _onHand() {
    if (!_isTimed) {
      return;
    }

    _followLater();
    setState(() {
      _turned = _scroll.offset;
      _chosen = min(_verseAt(_scroll.offset), _verses.length - 1);
    });
  }

  void _followLater() {
    _return?.cancel();
    _return = Timer(lyricsReturnDelay, _followAgain);
  }

  void _followAgain() {
    setState(() => _chosen = null);
    _reveal();
  }

  /// Goes to the chosen verse in the song.
  void _sing() {
    _return?.cancel();
    if (_verses[_highlighted].start case final Duration start) {
      unawaited(widget.player.seekTo(start));
      unawaited(widget.player.unpause());
    }
    _followAgain();
  }

  /// To the start of a verse, so that none is cut in half at the top.
  void _read(int direction) {
    final offset = _scroll.offset + direction * _readStep * _scroll.position.viewportDimension;
    _scrollTo(_tops[_verseAt(offset)]);
  }

  void _putBack() {
    _scrollTo(_tops[_first], isAtOnce: true);
    _firstOffset = _scroll.offset;
  }

  /// The verse at the top of the panel, or at the eye line when they are timed, when it is scrolled this far.
  int _verseAt(double offset) => max(0, _tops.lastIndexWhere((top) => top <= offset));

  void _reveal({bool isAtOnce = false}) {
    if (!_scroll.hasClients) {
      return;
    }

    _turned = null;
    _scrollTo(_middle, isAtOnce: isAtOnce);
  }

  /// Of the highlighted verse, which comes to the eye line.
  double get _middle => (_tops[_highlighted] + _tops[_highlighted + 1]) / 2;

  /// Verses that would stick out of the panel are left away, rather than cut in half.
  bool _isWhole(int index, double height) {
    final middle = _turned ?? _middle;
    return !_isTimed ||
        (_tops[index] >= middle - height * _eyeLine && _tops[index + 1] <= middle + height * (1 - _eyeLine));
  }

  void _scrollTo(double offset, {bool isAtOnce = false}) {
    final target = offset.clamp(0.0, _scroll.position.maxScrollExtent);
    isAtOnce
        ? _scroll.jumpTo(target)
        : _scroll.animateTo(target, duration: lyricsScrollDuration, curve: Curves.easeOutCubic);
  }

  /// Long lines break, so the verses differ in height. Knowing all heights lets only those on screen be drawn.
  void _measure(double width) {
    if (width == _width) {
      return;
    }

    _width = width;
    if (_scroll.hasClients && _scroll.offset != _firstOffset) {
      _first = _verseAt(_scroll.offset);
    }
    final painter = TextPainter(textDirection: TextDirection.ltr, textScaler: _scaler);
    _tops = [0];
    for (final verse in _verses) {
      painter
        ..text = TextSpan(text: verse.text, style: _style)
        ..layout(maxWidth: width - _inset.horizontal);
      _tops.add(_tops.last + painter.height + _inset.vertical);
    }
    painter.dispose();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _isTimed ? _reveal(isAtOnce: true) : _putBack();
      }
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _measure(constraints.maxWidth);
      final height = constraints.maxHeight;
      return RemoteArea(
        focusNode: widget.focusNode,
        canFocus: _canUse(height),
        onPress: _onPress,
        onFocusChange: _onFocusChange,
        child: Stack(
          children: [
            _buildVerses(height),
            if (!_isTimed && _tops.last > height)
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                child: _ReadMark(scroll: _scroll, part: height / _tops.last, isFocused: _hasFocus),
              ),
          ],
        ),
      );
    },
  );

  Widget _buildVerses(double height) => ListView.builder(
    controller: _scroll,
    // Lets the first and the last verse come to the eye line too.
    padding: _isTimed ? EdgeInsets.only(top: height * _eyeLine, bottom: height * (1 - _eyeLine)) : null,
    itemCount: _verses.length,
    itemExtentBuilder: (index, _) => index < _verses.length ? _tops[index + 1] - _tops[index] : null,
    itemBuilder: (context, index) => Pressable(
      onPress: _isTimed
          ? () {
              _chosen = index;
              _sing();
            }
          : null,
      child: _Verse(
        verse: _verses[index],
        style: _style,
        inset: _inset,
        distance: _isTimed ? index - _clock.index : null,
        position: _clock.position,
        isFocused: _isTimed && _hasFocus && index == _highlighted,
        isVisible: _isWhole(index, height),
      ),
    ),
  );
}

/// Which part of words that are too long is on screen, and whether the remote moves them.
class _ReadMark extends StatelessWidget {
  const _ReadMark({required this.scroll, required this.part, required this.isFocused});

  static const _width = 6.0;

  final ScrollController scroll;

  /// How much of the words fits.
  final double part;
  final bool isFocused;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: scroll,
    builder: (context, _) {
      final position = scroll.positions.firstOrNull;
      final end = position?.hasContentDimensions ?? false ? position!.maxScrollExtent : 0.0;
      return Container(
        width: _width,
        alignment: Alignment(0, end == 0 ? -1 : (position!.pixels / end * 2 - 1).clamp(-1, 1)),
        decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(_width / 2)),
        child: FractionallySizedBox(
          heightFactor: part,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: isFocused ? Palette.focus : Palette.textMuted,
              borderRadius: BorderRadius.circular(_width / 2),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
    },
  );
}

class _Verse extends StatelessWidget {
  const _Verse({
    required this.verse,
    required this.style,
    required this.inset,
    required this.distance,
    required this.position,
    required this.isFocused,
    required this.isVisible,
  });

  static const _dimPerVerse = 0.13;
  static const _dimmest = 0.25;

  final LyricVerse verse;
  final TextStyle style;
  final EdgeInsets inset;

  /// How many verses after the one being sung. Null for words without times.
  final int? distance;
  final Duration position;
  final bool isFocused;
  final bool isVisible;

  @override
  Widget build(BuildContext context) {
    if (!isVisible) {
      return const SizedBox.shrink();
    }

    final color = isFocused ? Palette.onFocus : Palette.text;
    final rest = color.withValues(alpha: 0.5);
    final sung = distance == 0 ? verse.sungAt(position) : verse.text.length;
    return Container(
      padding: inset,
      decoration: isFocused
          ? BoxDecoration(color: Palette.focus, borderRadius: BorderRadius.circular(Sizes.radius))
          : null,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: verse.text.substring(0, sung)),
            TextSpan(
              text: verse.text.substring(sung),
              style: TextStyle(color: rest),
            ),
          ],
        ),
        style: style.copyWith(color: isFocused ? color : color.withValues(alpha: _strength)),
      ),
    );
  }

  /// The further away, the fainter, so that the eye finds its place.
  double get _strength => switch (distance) {
    null => 0.9,
    0 => 1,
    final distance => (0.62 - distance.abs() * _dimPerVerse).clamp(_dimmest, 1),
  };
}
