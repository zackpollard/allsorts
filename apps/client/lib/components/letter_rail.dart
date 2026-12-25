import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/scrolling.dart';
import '../scope.dart';
import '../theme.dart';
import 'edges.dart';
import 'finger_hold.dart';
import 'pressable.dart';
import 'room.dart';
import 'room_text.dart';

/// A long list with the alphabet beside it, in the margin of the page. Where that is too small, the list gives way.
class WithLetters extends StatelessWidget {
  const WithLetters({super.key, required this.letters, this.top = 0, required this.child});

  /// Null while there are none.
  final LetterRail? letters;

  /// How far below the top of the list they begin.
  final double top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    final media = MediaQuery.of(context);
    final edges = WithinEdges.of(context);
    final gap = switch (ServicesScope.of(context).platform.atHand.value) {
      // The bar of the list is outside of them.
      (pointer: true, touch: _, keyboard: _) => ListBehavior.barRoom,
      (touch: true, pointer: _, keyboard: _) when !room.isAmple => 0.0,
      _ => 4.0,
    };
    final taken = letters == null || room.isAmple ? 0.0 : gap + LetterRail._roomIn(context) - room.margin;
    return Stack(
      children: [
        Positioned.fill(
          child: MediaQuery(
            data: media.copyWith(
              viewPadding:
                  media.viewPadding + EdgeInsetsDirectional.only(end: taken).resolve(Directionality.of(context)),
            ),
            child: child,
          ),
        ),
        if (letters case final LetterRail letters)
          PositionedDirectional(top: top, bottom: 20 + edges.bottom, end: edges.end + gap, child: letters),
      ],
    );
  }
}

/// The alphabet down the side of a long list. A letter that is [selected] cuts the list down to its names, until it is
/// chosen again. A finger can slide over them, and sees the one it is on beside itself.
class LetterRail extends StatefulWidget {
  const LetterRail({
    super.key,
    required this.selected,
    required this.onSelect,
    this.here,
    this.isInOrder = false,
    this.focusNode,
  });

  static const _letters = '#ABCDEFGHIJKLMNOPQRSTUVWXYZ';

  /// How wide they look where there are fingers. They take presses from more than that.
  static const _seenWidth = 26.0;

  final String? selected;

  /// Called with null for the one that is [selected].
  final ValueChanged<String?> onSelect;

  /// The one that the names in sight begin with.
  final ValueListenable<String?>? here;

  /// Whether each of them has its place in the list, so that the list goes along while a finger slides.
  final bool isInOrder;
  final FocusNode? focusNode;

  static double widthIn(BuildContext context) => switch (Room.of(context)) {
    Room(isAmple: true) => Sizes.gutter - 8,
    _ when Hands.canTouch(context) => fingerRoom,
    _ => _Letter._size,
  };

  /// What a list leaves them. On a narrow page a finger that comes down on the edge of a card there is on them, because the
  /// cards need all that is left.
  static double _roomIn(BuildContext context) =>
      Hands.canTouch(context) && Room.of(context).isNarrow ? 40 : widthIn(context);

  @override
  State<LetterRail> createState() => _LetterRailState();
}

class _LetterRailState extends State<LetterRail> {
  static const _letters = LetterRail._letters;

  /// What a letter needs from top to bottom at the usual size of texts, to be told from the next.
  static const _leastHeight = 14.0;

  late int _index = widget.selected == null ? 0 : _letters.indexOf(widget.selected!);
  bool _hasFocus = false;

  /// The finger that is on them.
  int? _finger;

  /// The letter under it.
  int? _under;

  /// The letter that the list went to while it slid.
  int? _reached;
  Timer? _rest;

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _index > 0:
        setState(() => _index--);
      case RemoteKey.down when _index < _letters.length - 1:
        setState(() => _index++);
      case RemoteKey.down:
        break;
      case RemoteKey.select:
        if (!press.isRepeat) {
          _select(_index);
        }
      case _:
        return false;
    }
    return true;
  }

  void _select(int index) {
    setState(() => _index = index);
    widget.onSelect(_letters[index] == widget.selected ? null : _letters[index]);
  }

  void _touch(PointerDownEvent event) {
    if (_finger == null && fingers.contains(event.kind)) {
      _finger = event.pointer;
      _slideTo(event.localPosition);
    }
  }

  void _slideTo(Offset place) {
    final index = (place.dy / context.size!.height * _letters.length).floor().clamp(0, _letters.length - 1);
    if (index == _under) {
      return;
    }

    _rest?.cancel();
    setState(() => _index = _under = index);
    if (widget.isInOrder && index != _reached) {
      _rest = Timer(letterDelay, () {
        _reached = index;
        _select(index);
      });
    }
  }

  void _lift({bool isTaken = false}) {
    _rest?.cancel();
    if (!isTaken && _index != _reached) {
      _select(_index);
    }
    setState(() => _finger = _under = _reached = null);
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    onPress: _onPress,
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: SizedBox(
      width: LetterRail.widthIn(context),
      child: Hands.of(context) == null
          ? _buildLetters(every: 1)
          : FingerKept(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _touch,
                onPointerMove: (event) => event.pointer == _finger ? _slideTo(event.localPosition) : null,
                onPointerUp: (event) => event.pointer == _finger ? _lift() : null,
                onPointerCancel: (event) => event.pointer == _finger ? _lift(isTaken: true) : null,
                child: LayoutBuilder(builder: _buildInHand),
              ),
            ),
    ),
  );

  Widget _buildInHand(BuildContext context, BoxConstraints constraints) {
    final height = constraints.maxHeight / _letters.length;
    final isSeenAtEnd = Hands.canTouch(context) && !Room.of(context).isAmple;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: SizedBox(
              width: isSeenAtEnd ? LetterRail._seenWidth : null,
              child: ValueListenableBuilder(
                valueListenable: widget.here ?? const AlwaysStoppedAnimation(null),
                builder: (context, here, _) =>
                    _buildLetters(every: (_leastHeight * RoomText.growthOf(context) / height).ceil(), here: here),
              ),
            ),
          ),
        ),
        if (_finger != null)
          PositionedDirectional(
            top: (height * (_index + 0.5) - _Slid._size / 2).clamp(0, constraints.maxHeight - _Slid._size),
            end: constraints.maxWidth + 8,
            child: _Slid(_letters[_index]),
          ),
      ],
    );
  }

  /// Where there is no room for all, there is one in [every] so many. The others are dots, and can be chosen as well.
  Widget _buildLetters({required int every, String? here}) {
    final lit = {
      if (_hasFocus || _finger != null) _index,
      for (final letter in [widget.selected, if (_finger == null) here])
        if (letter != null) _letters.indexOf(letter),
    };
    bool isShown(int index) =>
        lit.contains(index) || index % every == 0 && lit.every((other) => (other - index).abs() >= every);
    return Column(
      children: [
        for (var i = 0; i < _letters.length; i++)
          Expanded(
            child: Pressable(
              onHighlight: ({required isPointed}) => i == _index ? null : setState(() => _index = i),
              onPress: () => _select(i),
              child: _Letter(
                _letters[i],
                isFocused: _hasFocus && i == _index,
                isSelected: _letters[i] == widget.selected,
                isHere: _finger == null ? _letters[i] == here : i == _index,
                isShown: isShown(i),
              ),
            ),
          ),
      ],
    );
  }
}

class _Letter extends StatelessWidget {
  const _Letter(
    this.letter, {
    required this.isFocused,
    required this.isSelected,
    required this.isHere,
    required this.isShown,
  });

  static const _size = 30.0;

  final String letter;
  final bool isFocused;
  final bool isSelected;

  /// Whether the list is there.
  final bool isHere;

  /// Else there is a dot for it.
  final bool isShown;

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : (isSelected || isHere ? Palette.accent : Palette.textMuted);
    return Semantics(
      button: true,
      selected: isSelected || isHere,
      child: Center(
        // The highlighted letter is larger than its place, and covers a little of those beside it.
        child: OverflowBox(
          maxWidth: _size,
          maxHeight: _size,
          child: Container(
            width: _size,
            height: _size,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: isFocused ? Palette.focus : null, shape: BoxShape.circle),
            child: Text(
              isShown ? letter : '·',
              semanticsLabel: letter,
              style: TextStyles.small.copyWith(
                fontSize: isFocused || isSelected ? 19 : 14,
                height: 1,
                fontWeight: isFocused || isSelected || isHere ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The letter that a finger is on, where the finger does not hide it.
class _Slid extends StatelessWidget {
  const _Slid(this.letter);

  static const _size = 68.0;

  final String letter;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: _size,
      height: _size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: Palette.surfaceRaised, borderRadius: BorderRadius.circular(Sizes.radius)),
      child: Text(letter, style: TextStyles.display.copyWith(height: 1), textScaler: TextScaler.noScaling),
    ),
  );
}
