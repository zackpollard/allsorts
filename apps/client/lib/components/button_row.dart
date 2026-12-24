import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../theme.dart';
import 'highlight.dart';
import 'pressable.dart';
import 'row_ends.dart';

class RowAction {
  const RowAction({
    required this.label,
    required this.onSelect,
    this.id,
    this.icon,
    this.picture,
    this.count = 0,
    this.isOn = false,
    this.isIconOnly = false,
    this.beside,
    this.summons,
  });

  final String label;

  /// Lets the highlight stay on it when its label changes. Without one it goes by the label.
  final String? id;
  final IconData? icon;

  /// Shown instead of an icon.
  final Widget? picture;

  /// How much waits behind it. Nothing is said about none.
  final int count;
  final VoidCallback onSelect;

  /// Marks a choice that is in force, such as the open library.
  final bool isOn;

  /// Shows just the icon. The label is still read aloud.
  final bool isIconOnly;

  /// Stands after it, for the mouse alone. Only for those at the other end of the line, see [ButtonRow.trailing].
  final Widget? beside;

  /// Brings the highlight here each time it is a new one, such as the end of the episode before this.
  final Object? summons;

  String get _key => id ?? label;
}

/// Buttons side by side, as one stop for the remote.
///
/// The remote brings along what does not fit. For a mouse everything has to be in sight, so where it is used the names
/// give way, the last ones first, and leave their icons.
class ButtonRow extends StatefulWidget {
  const ButtonRow({
    super.key,
    required this.actions,
    this.focusNode,
    this.isAutofocused = false,
    this.isQuiet = false,
    this.isOpenEnded = false,
    this.pinned = 0,
    this.trailing = 0,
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

  /// How many of the first buttons stay in place while the others scroll.
  final int pinned;

  /// How many of the last buttons stay at the other end of the line.
  final int trailing;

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

  /// Whether the mouse brought the highlight to where it is. The row stays in its place for that, and nothing opens.
  bool _isPointed = false;

  /// Whether the highlight has moved since the last frame.
  bool _isMoving = false;

  List<GlobalKey> _newKeys() => [for (final _ in widget.actions) GlobalKey()];

  /// What is open, in a row for navigation.
  static RowAction? _openIn(ButtonRow row) =>
      row.isQuiet ? row.actions.where((action) => action.isOn).firstOrNull : null;

  int get _trailingStart => widget.actions.length - widget.trailing;

  int get _start => switch (_openIn(widget)) {
    final RowAction open => widget.actions.indexOf(open),
    null => 0,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another size of the screen has room for other buttons.
    MediaQuery.sizeOf(context);
    _revealAfterLayout();
  }

  @override
  void didUpdateWidget(ButtonRow old) {
    super.didUpdateWidget(old);
    final (index, count) = (_index, old.actions.length);
    if (old.actions.length != widget.actions.length) {
      _keys = _newKeys();
    }

    final summoned = widget.actions.indexWhere(
      (action) => action.summons != null && !old.actions.any((other) => other.summons == action.summons),
    );
    if (summoned >= 0) {
      _index = summoned;
      _wasReached = true;
      return _revealAfterLayout();
    }

    final isOtherOpen = _openIn(old)?._key != _openIn(widget)?._key;
    // The highlight goes to what was opened since, unless that comes after a highlight that has moved on.
    // Someone who has not been here yet comes in at the start.
    _index = (isOtherOpen && !_isMoving) || (!_hasFocus && !_wasReached)
        ? _start
        : followHighlight(
            _index,
            from: [for (final action in old.actions) action._key],
            to: [for (final action in widget.actions) action._key],
          );
    if (_index != index || widget.actions.length != count) {
      _revealAfterLayout();
    }
  }

  bool _onPress(RemotePress press) {
    if (_isPointed && press.key != RemoteKey.left && press.key != RemoteKey.right) {
      // Whoever goes on with the keys does so from here.
      _isPointed = false;
      widget.onHighlight?.call(_index);
    }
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

  bool _onTab(TabPress press) {
    if (_openIn(widget) != null) {
      return _onTabAmongPages(press);
    }

    final next = press.from(_index, count: widget.actions.length);
    if (next != null) {
      _highlight(next);
    }
    return next != null;
  }

  /// Whoever goes through a page with Tab does not want to open all the others. So only the one that is open is a stop,
  /// after what stays in place.
  bool _onTabAmongPages(TabPress press) {
    final isOnOther = _index >= widget.pinned && _index != _start;
    if (isOnOther && press.isForward && !press.isEntering) {
      return widget.onPress?.call(const RemotePress(RemoteKey.down, isRepeat: false)) ?? false;
    }

    final next = press.from(min(_index, widget.pinned), count: widget.pinned + 1);
    if (next != null) {
      _highlight(next < widget.pinned ? next : _start);
    }
    return next != null;
  }

  void _highlight(int index) {
    _isPointed = false;
    setState(() => _index = index);
    _isMoving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _isMoving = false);
    _reveal();
    widget.onHighlight?.call(index);
  }

  void _point(int index) {
    if (_isPointed && index == _index) {
      return;
    }

    _isPointed = true;
    setState(() => _index = index);
  }

  /// Rows longer than the screen follow the highlight. Only the row moves, not the page it is on.
  void _reveal({Duration duration = scrollDuration}) {
    if (_isPointed) {
      return;
    }

    // Whoever has gone on from a button that stays in place still wants to see what is open.
    final index = _index < widget.pinned && !_hasFocus ? _start : _index;
    if (index < widget.pinned || index >= _trailingStart) {
      return;
    }

    if (_keys.elementAtOrNull(index)?.currentContext case final BuildContext button) {
      unawaited(
        Scrollable.of(button).position.ensureVisible(
          button.findRenderObject()!,
          alignment: 0.5,
          duration: duration,
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _revealAfterLayout() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) {
      _reveal(duration: Duration.zero);
    }
  });

  @override
  Widget build(BuildContext context) {
    final pinned = min(widget.pinned, widget.actions.length);
    final hasMouse = Hands.of(context) != null;
    return RemoteArea(
      focusNode: widget.focusNode,
      isAutofocused: widget.isAutofocused,
      onPress: _onPress,
      onTab: _onTab,
      onFocusChange: (hasFocus) {
        setState(() {
          _hasFocus = hasFocus;
          _wasReached = _wasReached || hasFocus;
          // What the mouse only went over is not where someone was.
          _index = _isPointed && !hasFocus && _openIn(widget) != null ? _start : _index;
          _isPointed = _isPointed && hasFocus;
        });
        _revealAfterLayout();
      },
      child: _line([
        for (var index = 0; index < pinned; index++) _button(index),
        Flexible(
          fit: widget.trailing > 0 ? FlexFit.tight : FlexFit.loose,
          child: hasMouse
              ? LayoutBuilder(
                  builder: (context, room) => _buildMiddle(pinned, named: _countNames(pinned, room.maxWidth)),
                )
              : _buildMiddle(pinned),
        ),
        for (var index = _trailingStart; index < widget.actions.length; index++) ...[
          _button(index),
          ?widget.actions[index].beside,
        ],
      ]),
    );
  }

  /// The buttons that move along when there is no room for all. With a mouse, of those with an icon only the ones before
  /// [named] keep their name.
  Widget _buildMiddle(int pinned, {int? named}) => RowEnds(
    size: 32,
    margin: EdgeInsets.zero,
    isLasting: named != null,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: named != null || pinned + widget.trailing > 0 ? Clip.hardEdge : Clip.none,
      child: _line([
        for (var index = pinned; index < _trailingStart; index++)
          _button(index, isNameless: named != null && index >= named),
      ]),
    ),
  );

  /// Up to which button there is room for the names.
  int _countNames(int pinned, double room) {
    var excess = _gap * (_trailingStart - pinned - 1) - room;
    for (var index = pinned; index < _trailingStart; index++) {
      excess += _Button.measure(widget.actions[index], context);
    }

    var named = _trailingStart;
    while (excess > 0 && named > pinned) {
      named--;
      excess -=
          _Button.measure(widget.actions[named], context) -
          _Button.measure(widget.actions[named], context, isNameless: true);
    }
    return named;
  }

  double get _gap => widget.isQuiet ? 4 : 14;

  Widget _line(List<Widget> children) => Row(mainAxisSize: MainAxisSize.min, spacing: _gap, children: children);

  Widget _button(int index, {bool isNameless = false}) {
    final action = widget.actions[index];
    return Pressable(
      key: _keys[index],
      onHighlight: ({required isPointed}) => isPointed ? _point(index) : _highlight(index),
      onPress: action.onSelect,
      child: _Button(
        action: action,
        isFocused: _hasFocus && index == _index,
        isQuiet: widget.isQuiet,
        isNameless: isNameless,
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({required this.action, required this.isFocused, required this.isQuiet, required this.isNameless});

  static const _iconSize = 22.0;
  static const _gap = 9.0;

  final RowAction action;
  final bool isFocused;
  final bool isQuiet;

  /// Whether there is no room for its name. Without an icon it keeps it all the same.
  final bool isNameless;

  static bool _isShort(RowAction action, {required bool isNameless}) =>
      action.isIconOnly || isNameless && action.icon != null;

  static double _paddingOf(RowAction action, {required bool isNameless}) =>
      _isShort(action, isNameless: isNameless) ? 13 : 20;

  /// How wide it is, with the typeface and the size of texts of what is [around].
  static double measure(RowAction action, BuildContext around, {bool isNameless = false}) {
    final widths = [
      if (action.icon != null) _iconSize,
      if (!_isShort(action, isNameless: isNameless)) _measureText(action.label, around),
      if (action.count > 0) _measureText(formatNumber(action.count), around),
    ];
    return widths.fold(0.0, (sum, width) => sum + width) +
        _gap * (widths.length - 1) +
        2 * _paddingOf(action, isNameless: isNameless);
  }

  static double _measureText(String text, BuildContext around) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: DefaultTextStyle.of(around).style.merge(TextStyles.label)),
      textScaler: MediaQuery.textScalerOf(around),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : (isQuiet && !action.isOn ? Palette.textMuted : Palette.text);
    return Semantics(
      button: true,
      selected: action.isOn,
      label: [action.label, if (action.count > 0) formatNumber(action.count)].join(' '),
      excludeSemantics: true,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: _paddingOf(action, isNameless: isNameless), vertical: 11),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : (isQuiet ? Palette.clear : Palette.surfaceRaised),
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: _gap,
          children: [
            if (action.picture case final Widget picture)
              picture
            else if (action.icon case final IconData icon)
              Icon(icon, size: _iconSize, color: color),
            if (!_isShort(action, isNameless: isNameless))
              Text(action.label, style: TextStyles.label.copyWith(color: color)),
            if (action.count > 0) Text(formatNumber(action.count), style: TextStyles.label.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}
