import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import '../input/scrolling.dart';
import '../scope.dart';
import '../theme.dart';
import 'edges.dart';
import 'pressable.dart';
import 'room.dart';

/// A long list with the alphabet beside it, in the margin of the page. Where that is too small, the list gives way.
class WithLetters extends StatelessWidget {
  const WithLetters({super.key, required this.letters, required this.child});

  /// Null while there are none.
  final LetterRail? letters;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    final media = MediaQuery.of(context);
    final edges = WithinEdges.of(context);
    // The bar of the list is outside of them.
    final gap = ServicesScope.of(context).platform.atHand.value.pointer ? ListBehavior.barRoom : 4.0;
    final taken = letters == null || room.isAmple ? 0.0 : gap + LetterRail.widthIn(room) - room.margin;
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
          PositionedDirectional(top: 0, bottom: 20 + edges.bottom, end: edges.end + gap, child: letters),
      ],
    );
  }
}

/// The alphabet down the side of a long list. A letter that is [selected] cuts the list down to its names, until it is
/// chosen again.
class LetterRail extends StatefulWidget {
  const LetterRail({super.key, required this.selected, required this.onSelect, this.focusNode});

  static const _letters = '#ABCDEFGHIJKLMNOPQRSTUVWXYZ';

  final String? selected;

  /// Called with null for the one that is [selected].
  final ValueChanged<String?> onSelect;
  final FocusNode? focusNode;

  static double widthIn(Room room) => room.isAmple ? Sizes.gutter - 8 : _Letter._size;

  @override
  State<LetterRail> createState() => _LetterRailState();
}

class _LetterRailState extends State<LetterRail> {
  static const _letters = LetterRail._letters;

  late int _index = widget.selected == null ? 0 : _letters.indexOf(widget.selected!);
  bool _hasFocus = false;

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

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    onPress: _onPress,
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: SizedBox(
      width: LetterRail.widthIn(Room.of(context)),
      child: Column(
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
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _Letter extends StatelessWidget {
  const _Letter(this.letter, {required this.isFocused, required this.isSelected});

  static const _size = 30.0;

  final String letter;
  final bool isFocused;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : (isSelected ? Palette.accent : Palette.textMuted);
    return Semantics(
      button: true,
      selected: isSelected,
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
              letter,
              style: TextStyles.small.copyWith(
                fontSize: isFocused || isSelected ? 19 : 14,
                height: 1,
                fontWeight: isFocused || isSelected ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
