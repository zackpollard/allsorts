import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'pressable.dart';
import 'tv_canvas.dart';

enum _KeyAction { type, shift, symbols, space, erase, done }

class _Key {
  const _Key(this.text, {this.action = _KeyAction.type, this.width = 1});

  final String text;
  final _KeyAction action;
  final int width;
}

enum KeyboardLayout {
  /// For addresses, names and passwords.
  full,

  /// Letters and digits in alphabetical order, to stand beside results.
  plain,
  digits,
}

/// Our own on-screen keyboard, so typing is the same on every TV.
class TvKeyboard extends StatefulWidget {
  const TvKeyboard({
    super.key,
    required this.onType,
    required this.onErase,
    this.onDone,
    this.focusNode,
    this.shortcuts = const [],
    this.layout = KeyboardLayout.full,
    this.hasPoint = false,
    this.onLeave,
  });

  /// Text to add at the end. Several can arrive before the next frame, so the
  /// receiver keeps the text, not the keyboard.
  final ValueChanged<String> onType;
  final VoidCallback onErase;

  /// Without it there is no Done key, as when searching while typing.
  final VoidCallback? onDone;
  final FocusNode? focusNode;

  /// Whole pieces of text worth one key, such as `.com`.
  final List<String> shortcuts;

  final KeyboardLayout layout;

  /// Whether the digits have a point beside them, for numbers that can have one.
  final bool hasPoint;

  /// Called when going on past the edge. Returns whether focus moved.
  final bool Function()? onLeave;

  @override
  State<TvKeyboard> createState() => _TvKeyboardState();
}

class _TvKeyboardState extends State<TvKeyboard> {
  static const _letters = ['1234567890', 'qwertyuiop', 'asdfghjkl-', 'zxcvbnm._:'];
  static const _symbols = ['1234567890', r'!@#$%^&*()', '+=/\\|~`"\'?', '[]{}<>,;€£'];
  static const _plain = ['abcdef', 'ghijkl', 'mnopqr', 'stuvwx', 'yz1234', '567890'];
  static const _digits = ['123', '456', '789'];
  static const _keyHeight = 52.0;
  static const _gap = 6.0;

  /// The first row of letters.
  late int _row = _isFull ? 1 : 0;
  int _column = 0;
  bool _isShifted = false;
  bool _isSymbols = false;
  bool _hasFocus = false;

  /// Whether what stands beside the keyboard comes after its left edge.
  bool get _isMirrored => Directionality.of(context) == TextDirection.rtl;

  bool get _isFull => widget.layout == KeyboardLayout.full;

  List<List<_Key>> get _rows {
    final characters = switch (widget.layout) {
      KeyboardLayout.full => _isSymbols ? _symbols : _letters,
      KeyboardLayout.plain => _plain,
      KeyboardLayout.digits => _digits,
    };
    return [
      for (final row in characters)
        [for (final character in row.split('')) _Key(_isShifted ? character.toUpperCase() : character)],
      if (widget.shortcuts.isNotEmpty) [for (final shortcut in widget.shortcuts) _Key(shortcut)],
      [
        if (_isFull) ...[
          _Key(t('shift'), action: _KeyAction.shift, width: 2),
          _Key(_isSymbols ? 'abc' : '#+=', action: _KeyAction.symbols, width: 2),
        ],
        if (widget.layout == KeyboardLayout.digits) ...[
          if (widget.hasPoint) const _Key('.'),
          const _Key('0'),
        ] else
          _Key(t('space'), action: _KeyAction.space, width: 2),
        _Key(t('delete'), action: _KeyAction.erase, width: 2),
        if (widget.onDone != null) _Key(t('done'), action: _KeyAction.done, width: 2),
      ],
    ];
  }

  bool _onPress(RemotePress press) {
    final rows = _rows;
    switch (press.key) {
      case RemoteKey.up when _row > 0:
        _moveTo(rows, _row - 1);
      case RemoteKey.down when _row < rows.length - 1:
        _moveTo(rows, _row + 1);
      case RemoteKey.left when _column > 0:
        setState(() => _column--);
      case RemoteKey.right when _column < rows[_row].length - 1:
        setState(() => _column++);
      case RemoteKey.left when _isMirrored:
        return widget.onLeave?.call() ?? true;
      case RemoteKey.right when !_isMirrored:
        return widget.onLeave?.call() ?? true;
      case RemoteKey.select:
        _use(rows[_row][_column], isRepeat: press.isRepeat);
      case _:
        return false;
    }
    return true;
  }

  void _point(int row, int column) {
    if (row == _row && column == _column) {
      return;
    }

    setState(() {
      _row = row;
      _column = column;
    });
  }

  /// Rows differ in how many keys they have, so this goes to the key straight above or below.
  void _moveTo(List<List<_Key>> rows, int row) {
    final centre = _centres(rows[_row])[_column];
    final distances = _centres(rows[row]).map((other) => (other - centre).abs()).toList();
    final nearest = distances.reduce((a, b) => a <= b ? a : b);
    setState(() {
      _row = row;
      _column = distances.indexOf(nearest);
    });
  }

  List<double> _centres(List<_Key> row) {
    final total = row.fold(0, (sum, key) => sum + key.width);
    var left = 0;
    return [for (final key in row) ((left += key.width) - key.width / 2) / total];
  }

  void _use(_Key key, {bool isRepeat = false}) {
    if (key.action == _KeyAction.erase) {
      return widget.onErase();
    }

    if (isRepeat) {
      return;
    }

    switch (key.action) {
      case _KeyAction.type:
        _type(key.text);
      case _KeyAction.space:
        _type(' ');
      case _KeyAction.shift:
        setState(() => _isShifted = !_isShifted);
      case _KeyAction.symbols:
        setState(() => _isSymbols = !_isSymbols);
      case _KeyAction.done:
        widget.onDone!();
      case _KeyAction.erase:
        break;
    }
  }

  void _type(String text) {
    widget.onType(text);
    if (_isShifted) {
      setState(() => _isShifted = false);
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
    // The letters stay where they are on every keyboard.
    textDirection: TextDirection.ltr,
    child: RemoteArea(
      focusNode: widget.focusNode,
      isAutofocused: true,
      onPress: _onPress,
      onCharacter: _type,
      onErase: widget.onErase,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: _gap,
        children: [
          for (final (row, keys) in _rows.indexed)
            Row(
              spacing: _gap,
              children: [
                for (final (column, key) in keys.indexed)
                  Expanded(
                    flex: key.width,
                    child: Pressable(
                      onPress: () => _use(key),
                      onHighlight: ({required isPointed}) => _point(row, column),
                      isTyping: true,
                      child: _KeyCap(
                        label: key.text,
                        // Seven rows of keys stand under a line of text in the search.
                        height: _keyHeight - TvCanvas.missingHeight(context) / 14,
                        isFocused: _hasFocus && row == _row && column == _column,
                        isOn: _isShifted && key.action == _KeyAction.shift,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    ),
  );
}

class _KeyCap extends StatelessWidget {
  const _KeyCap({required this.label, required this.height, required this.isFocused, required this.isOn});

  final String label;
  final double height;
  final bool isFocused;
  final bool isOn;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: isFocused ? Palette.focus : (isOn ? Palette.accent : Palette.surfaceRaised),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      label,
      style: TextStyles.label.copyWith(fontSize: 19, color: isFocused || isOn ? Palette.onFocus : Palette.text),
    ),
  );
}
