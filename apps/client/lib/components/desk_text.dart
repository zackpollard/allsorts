import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/front_screen.dart';
import '../input/hands.dart';
import '../input/shortcuts.dart';
import '../scope.dart';
import '../theme.dart';
import 'edit_menu.dart';

/// One line of text that is typed on a real keyboard, as in every program on a computer: with a cursor, a selection,
/// copy and paste, undo, and whatever other scripts are typed with. [DeskField] puts it in a box.
///
/// Enter goes on. So do the arrows once they have nowhere to go in the text: to what is around it. Letters stay here,
/// also those that do something else on the same page.
class DeskText extends StatefulWidget {
  const DeskText({
    super.key,
    required this.controller,
    required this.label,
    this.textKey,
    this.focusNode,
    this.onChanged,
    this.onDone,
    this.isAutofocused = true,
    this.isHidden = false,
    this.isPrivate = false,
    this.isUnseen = false,
    this.keyboard = TextInputType.text,
    this.action = TextInputAction.done,
    this.roomBelow = roomAround,
    this.formatters = const [],
    this.autofillHints = const [],
  });

  /// How much of what is around it scrolls into sight along with it.
  static const roomAround = 20.0;

  /// The one that someone types into now.
  static EditableTextState? get inUse =>
      FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();

  /// Whether someone is choosing the right words for what they typed, and every key is for that. Where such keys do not
  /// come here, a word can be marked like that for as long as somebody types it, and the keys are still for the text.
  static bool isComposing(BuildContext context) => switch (inUse?.textEditingValue) {
    final TextEditingValue value when ServicesScope.of(context).platform.hasKeysOfComposing =>
      value.isComposingRangeValid && !value.composing.isCollapsed,
    _ => false,
  };

  /// Puts [text] in place of what is in the one in use. Returns false where there is none.
  static bool fill(String text) {
    final field = inUse;
    field?.userUpdateTextEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
      SelectionChangedCause.keyboard,
    );
    return field != null;
  }

  /// Scrolls to the one in use, with what belongs below it. Flutter does so when it gets the focus or the keyboard comes,
  /// but not when something above it has grown.
  static void showInUse() {
    if (inUse case EditableTextState(:final renderEditable, :final textEditingValue, :final widget)) {
      final caret = renderEditable.getLocalRectForCaret(
        TextPosition(offset: max(0, textEditingValue.selection.extentOffset)),
      );
      renderEditable.showOnScreen(
        rect: widget.scrollPadding.inflateRect(caret),
        duration: scrollDuration,
        curve: Curves.easeOutCubic,
      );
    }
  }

  final TextEditingController controller;

  /// What it is for, read aloud.
  final String label;

  /// For what marks text with the mouse.
  final GlobalKey<EditableTextState>? textKey;
  final FocusNode? focusNode;

  /// Called for what is typed or pasted, not for what is put into [controller].
  final ValueChanged<String>? onChanged;
  final VoidCallback? onDone;
  final bool isAutofocused;

  /// Shows only how long the text is.
  final bool isHidden;

  /// For passwords and PINs. Nothing may learn from it, such as the word suggestions of the device, and input
  /// methods for other scripts leave it alone.
  final bool isPrivate;

  /// Something else shows what is typed. The arrows then go straight past it.
  final bool isUnseen;

  /// The keys that a device without a keyboard of its own shows, for what [isPrivate] is not.
  final TextInputType keyboard;

  /// What Enter leads to. Such a keyboard says so.
  final TextInputAction action;

  /// The same for what is below it, such as the button that leads on.
  final double roomBelow;
  final List<TextInputFormatter> formatters;

  /// What a password manager can fill in, see [AutofillHints].
  final List<String> autofillHints;

  @override
  State<DeskText> createState() => _DeskTextState();
}

class _DeskTextState extends State<DeskText> {
  static final _enter = {LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter};

  /// What someone presses who uses their phone as the remote.
  static final _select = {LogicalKeyboardKey.select, LogicalKeyboardKey.gameButtonA};
  static final _upAndDown = {LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown};
  static final _sideways = {LogicalKeyboardKey.arrowLeft: false, LogicalKeyboardKey.arrowRight: true};

  final _ownNode = FocusNode();
  late final _actions = {
    ExtendSelectionByCharacterIntent: _Within<ExtendSelectionByCharacterIntent>(
      (intent) => !intent.collapseSelection || _canGo(isForward: intent.forward),
    ),
    ExtendSelectionVerticallyToAdjacentLineIntent: _Within<ExtendSelectionVerticallyToAdjacentLineIntent>(
      (intent) => !intent.collapseSelection,
    ),
  };

  TextEditingValue get _value => widget.controller.value;

  @override
  void initState() {
    super.initState();
    // Whatever had it before may have listened to its keys, and Flutter's text field would leave that as it is.
    widget.focusNode?.onKeyEvent = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeOver());
  }

  /// Flutter makes a field ready when it gets the focus, and so does everything that asks for [DeskText.inUse]. One that
  /// has it from the page before would show no cursor, and no letter would arrive.
  void _takeOver() {
    if (mounted && (widget.focusNode?.hasPrimaryFocus ?? false)) {
      widget.focusNode!.unfocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
      widget.focusNode!.requestFocus();
    }
  }

  @override
  void dispose() {
    _ownNode.dispose();
    super.dispose();
  }

  bool _canGo({required bool isForward}) {
    if (widget.isUnseen) {
      return false;
    }

    final selection = _value.selection;
    return !selection.isCollapsed || selection.extentOffset != (isForward ? _value.text.length : 0);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (DeskText.isComposing(context)) {
      return KeyEventResult.skipRemainingHandlers;
    }

    if (event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    if (_enter.contains(key) || _select.contains(key)) {
      return _onEnter(event);
    }

    if (!_leadsOut(key)) {
      return KeyEventResult.ignored;
    }

    // Whoever holds an arrow wants the end of the text, and not what comes after it.
    if (event is! KeyRepeatEvent || !_sideways.containsKey(key)) {
      _offerAround(event);
    }
    return KeyEventResult.handled;
  }

  /// Whether this is an arrow that has nowhere to go in the text. With other keys it is for marking and for whole words.
  bool _leadsOut(LogicalKeyboardKey key) {
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isShiftPressed || keyboard.isControlPressed || keyboard.isAltPressed || keyboard.isMetaPressed) {
      return false;
    }

    return _upAndDown.contains(key) || (_sideways[key] != null && !_canGo(isForward: _sideways[key]!));
  }

  /// Shows a key to everything around the text, until something uses it. On a Mac nothing there would see an arrow by
  /// itself, because Flutter's shortcuts for text leave them all to the system.
  void _offerAround(KeyEvent event) {
    final nearest = Focus.of(context, scopeOk: true, createDependency: false);
    for (final node in [nearest, ...nearest.ancestors]) {
      if (node.onKeyEvent?.call(node, event) == KeyEventResult.handled) {
        return;
      }
    }
  }

  KeyEventResult _onEnter(KeyEvent event) {
    if (event is KeyRepeatEvent || FrontScreen.notePress(context, isTyping: _value.text.isNotEmpty)) {
      return KeyEventResult.handled;
    }

    if (_select.contains(event.logicalKey)) {
      widget.onDone?.call();
      return KeyEventResult.handled;
    }

    // Comes back as the end of typing, unless whatever other scripts are typed with has a use for it.
    return KeyEventResult.skipRemainingHandlers;
  }

  /// Leaves letters to the text, before anything around it takes them for a command.
  KeyEventResult _keepLetters(FocusNode _, KeyEvent event) {
    final character = event.character;
    final isLetter = character != null && character.isNotEmpty && character.codeUnitAt(0) >= 0x20;
    if (!isLetter || isShortcut(event)) {
      return KeyEventResult.ignored;
    }

    // Nobody would see that a digit was held down a little too long.
    final isTooLong = widget.isUnseen && event is KeyRepeatEvent;
    return isTooLong ? KeyEventResult.handled : KeyEventResult.skipRemainingHandlers;
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: _actions,
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _keepLetters,
      child: DefaultTextEditingShortcuts(
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: MergeSemantics(
            child: Semantics(label: widget.label, child: _text(context)),
          ),
        ),
      ),
    ),
  );

  /// What is not to be seen has keys of its own on the page for a finger, and the keyboard of a phone would lie over them.
  TextInputType get _keyboard {
    if (widget.isUnseen && Hands.canTouch(context)) {
      return TextInputType.none;
    }

    if (widget.isPrivate) {
      return TextInputType.visiblePassword;
    }

    // As for mail, a keyboard corrects nothing in the name of an account, and puts no space after what it suggests.
    return widget.autofillHints.contains(AutofillHints.username) ? TextInputType.emailAddress : widget.keyboard;
  }

  Widget _text(BuildContext context) => EditableText(
    key: widget.textKey,
    controller: widget.controller,
    focusNode: widget.focusNode ?? _ownNode,
    autofocus: widget.isAutofocused,
    style: DefaultTextStyle.of(
      context,
    ).style.merge(TextStyles.heading).copyWith(color: widget.isUnseen ? Palette.clear : null),
    cursorColor: Palette.accent,
    backgroundCursorColor: Palette.textMuted,
    showCursor: !widget.isUnseen,
    selectionColor: widget.isUnseen ? Palette.clear : Palette.marked,
    selectionControls: EditMenu.noHandles,
    contextMenuBuilder: widget.isUnseen ? null : EditMenu.of,
    rendererIgnoresPointer: true,
    obscureText: widget.isHidden,
    // Otherwise the window of an input method shows in clear what is hidden here, and makes other letters of it.
    keyboardType: _keyboard,
    textInputAction: widget.action,
    scrollPadding: EdgeInsets.all(DeskText.roomAround).copyWith(bottom: widget.roomBelow),
    autocorrect: false,
    // iOS would put other signs in their place, and then no name or address is right.
    smartQuotesType: SmartQuotesType.disabled,
    smartDashesType: SmartDashesType.disabled,
    enableSuggestions: !widget.isPrivate,
    enableIMEPersonalizedLearning: !widget.isPrivate,
    keyboardAppearance: Brightness.dark,
    autofillHints: widget.autofillHints,
    inputFormatters: widget.formatters,
    onChanged: widget.onChanged,
    // Without this it would lose focus.
    onEditingComplete: () => widget.onDone?.call(),
    // So would a click beside it.
    onTapOutside: (_) => widget.textKey?.currentState?.hideToolbar(),
  );
}

/// Moves the cursor only where [canMove] says so. There are other keys for it than the arrows, and an arrow that nothing
/// around the text had a use for ends at Flutter's shortcuts for the whole app.
class _Within<T extends Intent> extends Action<T> {
  _Within(this.canMove);

  final bool Function(T intent) canMove;

  @override
  bool isEnabled(T intent) => canMove(intent);

  @override
  Object? invoke(T intent) => callingAction?.invoke(intent);
}
