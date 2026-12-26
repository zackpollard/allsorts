import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'desk_text.dart';
import 'pressable.dart';
import 'room_text.dart';

/// A box to type a line of text in at a desk, in place of the [TextInput] of a TV.
class DeskField extends StatefulWidget {
  const DeskField({
    super.key,
    required this.controller,
    required this.label,
    this.hint = '',
    this.focusNode,
    this.onChanged,
    this.onDone,
    this.isAutofocused = true,
    this.isSecret = false,
    this.keyboard = TextInputType.text,
    this.isFollowed = false,
    this.isSearch = false,
    this.roomBelow = DeskText.roomAround,
    this.autofillHints = const [],
  });

  /// See [heightIn].
  static const _height = 58.0;

  /// Holds the text.
  final TextEditingController controller;

  /// See [DeskText.label].
  final String label;

  /// Stands there while there is no text.
  final String hint;
  final FocusNode? focusNode;

  /// See [DeskText.onChanged].
  final ValueChanged<String>? onChanged;
  final VoidCallback? onDone;
  final bool isAutofocused;

  /// Shows only how long the text is, until someone wants to see it.
  final bool isSecret;

  /// See [DeskText.keyboard].
  final TextInputType keyboard;

  /// Whether the next line to type in follows.
  final bool isFollowed;

  /// Says at its start that something is looked for here, and has a button at its end that empties it.
  final bool isSearch;

  /// See [DeskText.roomBelow].
  final double roomBelow;

  /// See [DeskText.autofillHints].
  final List<String> autofillHints;

  static double heightIn(BuildContext context) => _height * RoomText.growthOf(context);

  @override
  State<DeskField> createState() => _DeskFieldState();
}

class _DeskFieldState extends State<DeskField> implements TextSelectionGestureDetectorBuilderDelegate {
  final _ownNode = FocusNode();
  final _button = FocusNode();
  late final _mouse = TextSelectionGestureDetectorBuilder(delegate: this);
  bool _isRevealed = false;

  FocusNode get _node => widget.focusNode ?? _ownNode;

  @override
  final editableTextKey = GlobalKey<EditableTextState>();

  @override
  bool get forcePressEnabled => false;

  @override
  bool get selectionEnabled => true;

  @override
  void dispose() {
    _ownNode.dispose();
    _button.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.right when _node.hasFocus && _hasButton:
        _button.requestFocus();
      case RemoteKey.left when _button.hasFocus:
        // Back to where the cursor was. Focus alone would mark everything.
        editableTextKey.currentState!.requestKeyboard();
      case _:
        return false;
    }
    return true;
  }

  bool get _hasButton => widget.isSecret || _isEmptiable;

  bool get _isEmptiable => widget.isSearch && widget.controller.text.isNotEmpty;

  void _reveal() => setState(() => _isRevealed = !_isRevealed);

  void _empty() {
    widget.controller.clear();
    widget.onChanged?.call('');
    editableTextKey.currentState!.requestKeyboard();
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: ListenableBuilder(
      listenable: _node,
      builder: (context, child) => Container(
        height: DeskField.heightIn(context),
        decoration: BoxDecoration(
          color: Palette.surface,
          borderRadius: BorderRadius.circular(Sizes.radius),
          border: Border.all(color: _node.hasFocus ? Palette.accent : Palette.surfaceRaised, width: 2),
        ),
        child: child,
      ),
      child: Row(
        children: [
          if (widget.isSearch)
            const Padding(
              padding: EdgeInsetsDirectional.only(start: 16),
              child: Icon(AppIcons.search, size: 24, color: Palette.textMuted),
            ),
          Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.text,
              child: _mouse.buildGestureDetector(
                behavior: HitTestBehavior.opaque,
                child: Container(
                  height: double.infinity,
                  padding: EdgeInsets.symmetric(horizontal: widget.isSearch ? 12 : 18),
                  child: Stack(alignment: AlignmentDirectional.centerStart, children: [_hint(), _text()]),
                ),
              ),
            ),
          ),
          if (widget.isSecret)
            _FieldButton(
              icon: _isRevealed ? AppIcons.visibilityOff : AppIcons.visibility,
              label: t(_isRevealed ? 'password_hide' : 'password_show'),
              focusNode: _button,
              onSelect: _reveal,
            ),
          ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) => _isEmptiable
                ? _FieldButton(icon: AppIcons.close, label: t('text_empty'), focusNode: _button, onSelect: _empty)
                : const SizedBox.shrink(),
          ),
        ],
      ),
    ),
  );

  Widget _hint() => ExcludeSemantics(
    child: ValueListenableBuilder(
      valueListenable: widget.controller,
      builder: (context, value, _) => value.text.isEmpty && widget.hint.isNotEmpty
          // Large texts do not go into the box otherwise.
          ? FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(widget.hint, style: TextStyles.heading.copyWith(color: Palette.textMuted)),
            )
          : const SizedBox.shrink(),
    ),
  );

  Widget _text() => DeskText(
    controller: widget.controller,
    label: widget.label,
    textKey: editableTextKey,
    focusNode: _node,
    onChanged: widget.onChanged,
    onDone: widget.onDone,
    isAutofocused: widget.isAutofocused,
    isHidden: widget.isSecret && !_isRevealed,
    isPrivate: widget.isSecret,
    keyboard: widget.keyboard,
    action: switch (widget) {
      DeskField(isSearch: true) => TextInputAction.search,
      DeskField(isFollowed: true) => TextInputAction.next,
      _ => TextInputAction.done,
    },
    roomBelow: widget.roomBelow,
    autofillHints: widget.autofillHints,
  );
}

/// Stands at the end of a field, and does something with what was typed.
class _FieldButton extends StatefulWidget {
  const _FieldButton({required this.icon, required this.label, required this.focusNode, required this.onSelect});

  final IconData icon;
  final String label;
  final FocusNode focusNode;
  final VoidCallback onSelect;

  @override
  State<_FieldButton> createState() => _FieldButtonState();
}

class _FieldButtonState extends State<_FieldButton> {
  bool _hasFocus = false;

  bool _onPress(RemotePress press) {
    if (press.key != RemoteKey.select) {
      return false;
    }

    if (!press.isRepeat) {
      widget.onSelect();
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    onPress: _onPress,
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: Semantics(
      container: true,
      button: true,
      label: widget.label,
      child: Pressable(
        onPress: widget.onSelect,
        child: Container(
          width: 46,
          height: 42,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: _hasFocus ? Palette.focus : null,
            borderRadius: BorderRadius.circular(Sizes.radius - 4),
          ),
          child: Icon(widget.icon, size: 24, color: _hasFocus ? Palette.onFocus : Palette.textMuted),
        ),
      ),
    ),
  );
}
