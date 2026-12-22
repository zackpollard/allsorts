import 'dart:async';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'highlight.dart';

class RowAction {
  const RowAction({
    required this.label,
    required this.onSelect,
    this.icon,
    this.picture,
    this.isOn = false,
    this.isIconOnly = false,
  });

  final String label;
  final IconData? icon;

  /// Shown instead of an icon.
  final Widget? picture;
  final VoidCallback onSelect;

  /// Marks a choice that is in force, such as the open library.
  final bool isOn;

  /// Shows just the icon. The label is still read aloud.
  final bool isIconOnly;
}

/// Buttons side by side, as one stop for the remote.
class ButtonRow extends StatefulWidget {
  const ButtonRow({
    super.key,
    required this.actions,
    this.focusNode,
    this.isAutofocused = false,
    this.isQuiet = false,
    this.isOpenEnded = false,
    this.onHighlight,
    this.onPress,
  });

  final List<RowAction> actions;
  final FocusNode? focusNode;
  final bool isAutofocused;

  /// Without a background until focused, for navigation.
  final bool isQuiet;

  /// Whether left and right at the ends are left to whatever is around the row.
  final bool isOpenEnded;

  /// Called when another button is highlighted.
  final ValueChanged<int>? onHighlight;

  /// Sees every press first. Returns whether it used it.
  final bool Function(RemotePress press)? onPress;

  @override
  State<ButtonRow> createState() => _ButtonRowState();
}

class _ButtonRowState extends State<ButtonRow> {
  late int _index = _start;
  late List<GlobalKey> _keys = _newKeys();
  bool _hasFocus = false;
  bool _wasReached = false;

  List<GlobalKey> _newKeys() => [for (final _ in widget.actions) GlobalKey()];

  /// What is open, in a row for navigation.
  static RowAction? _openIn(ButtonRow row) =>
      row.isQuiet ? row.actions.where((action) => action.isOn).firstOrNull : null;

  int get _start => switch (_openIn(widget)) {
    final RowAction open => widget.actions.indexOf(open),
    null => 0,
  };

  @override
  void didUpdateWidget(ButtonRow old) {
    super.didUpdateWidget(old);
    if (old.actions.length != widget.actions.length) {
      _keys = _newKeys();
    }

    final isOtherOpen = _openIn(old)?.label != _openIn(widget)?.label;
    // Someone who is elsewhere comes in at what was opened since, and someone who has not been here yet at the start.
    _index = !_hasFocus && (!_wasReached || isOtherOpen)
        ? _start
        : followHighlight(
            _index,
            from: [for (final action in old.actions) action.label],
            to: [for (final action in widget.actions) action.label],
          );
  }

  bool _onPress(RemotePress press) {
    if (widget.onPress?.call(press) ?? false) {
      return true;
    }

    switch (press.key) {
      case RemoteKey.left when _index > 0:
        _highlight(_index - 1);
      case RemoteKey.right when _index < widget.actions.length - 1:
        _highlight(_index + 1);
      case RemoteKey.left || RemoteKey.right when !widget.isOpenEnded:
        break;
      case RemoteKey.select when widget.actions.isNotEmpty:
        if (!press.isRepeat) {
          widget.actions[_index].onSelect();
        }
      case _:
        return false;
    }
    return true;
  }

  void _highlight(int index) {
    setState(() => _index = index);
    // Rows longer than the screen follow the highlight. Only the row moves, not the page it is on.
    if (_keys[index].currentContext case final BuildContext button) {
      unawaited(
        Scrollable.of(button).position.ensureVisible(
          button.findRenderObject()!,
          alignment: 0.5,
          duration: scrollDuration,
          curve: Curves.easeOutCubic,
        ),
      );
    }
    widget.onHighlight?.call(index);
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onFocusChange: (hasFocus) => setState(() {
      _hasFocus = hasFocus;
      _wasReached = _wasReached || hasFocus;
    }),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: widget.isQuiet ? 4 : 14,
        children: [
          for (final (index, action) in widget.actions.indexed)
            GestureDetector(
              key: _keys[index],
              onTap: () {
                _highlight(index);
                action.onSelect();
              },
              child: _Button(action: action, isFocused: _hasFocus && index == _index, isQuiet: widget.isQuiet),
            ),
        ],
      ),
    ),
  );
}

class _Button extends StatelessWidget {
  const _Button({required this.action, required this.isFocused, required this.isQuiet});

  final RowAction action;
  final bool isFocused;
  final bool isQuiet;

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : (isQuiet && !action.isOn ? Palette.textMuted : Palette.text);
    return Semantics(
      button: true,
      selected: action.isOn,
      label: action.label,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: action.isIconOnly ? 13 : 20, vertical: 11),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : (isQuiet ? Palette.clear : Palette.surfaceRaised),
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 9,
          children: [
            if (action.picture case final Widget picture)
              picture
            else if (action.icon case final IconData icon)
              Icon(icon, size: 22, color: color),
            if (!action.isIconOnly) Text(action.label, style: TextStyles.label.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}
