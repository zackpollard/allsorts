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

  /// See [DeskText.isFollowed].
  final bool isFollowed;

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
  final _eye = FocusNode();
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
    _eye.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.right when widget.isSecret && _node.hasFocus:
        _eye.requestFocus();
      case RemoteKey.left when _eye.hasFocus:
        // Back to where the cursor was. Focus alone would mark everything.
        editableTextKey.currentState!.requestKeyboard();
      case _:
        return false;
    }
    return true;
  }

  void _reveal() => setState(() => _isRevealed = !_isRevealed);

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
          Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.text,
              child: _mouse.buildGestureDetector(
                behavior: HitTestBehavior.opaque,
                child: Container(
                  height: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Stack(alignment: AlignmentDirectional.centerStart, children: [_hint(), _text()]),
                ),
              ),
            ),
          ),
          if (widget.isSecret) _Eye(focusNode: _eye, isOpen: _isRevealed, onSelect: _reveal),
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
    isFollowed: widget.isFollowed,
    roomBelow: widget.roomBelow,
    autofillHints: widget.autofillHints,
  );
}

/// Shows a password to whoever typed it.
class _Eye extends StatefulWidget {
  const _Eye({required this.focusNode, required this.isOpen, required this.onSelect});

  final FocusNode focusNode;
  final bool isOpen;
  final VoidCallback onSelect;

  @override
  State<_Eye> createState() => _EyeState();
}

class _EyeState extends State<_Eye> {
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
      button: true,
      label: t(widget.isOpen ? 'password_hide' : 'password_show'),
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
          child: Icon(
            widget.isOpen ? AppIcons.visibilityOff : AppIcons.visibility,
            size: 24,
            color: _hasFocus ? Palette.onFocus : Palette.textMuted,
          ),
        ),
      ),
    ),
  );
}
