import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../input/hands.dart';
import '../theme.dart';
import 'desk_text.dart';
import 'edit_menu.dart';

/// Text that a mouse can mark, to copy it with a key or with its other button. On a TV this is only its [child].
///
/// The highlight and the keys stay where they are meanwhile. What can be clicked belongs outside of it. With several
/// texts in it, each goes into a [MarkableLine].
class Markable extends StatefulWidget {
  const Markable({super.key, this.buildAll, required this.child});

  /// Has everything in it built, also what is far out of sight. Only what is there can be marked.
  final VoidCallback? buildAll;
  final Widget child;

  @override
  State<Markable> createState() => _MarkableState();
}

class _MarkableState extends State<Markable> {
  /// These leave what is marked alone, because a shortcut starts with them.
  static final _modifiers = {
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  /// Otherwise a click on the text would take the keys away from the page.
  final _noFocus = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _region = GlobalKey<SelectableRegionState>();
  late final Hands? _hands = Hands.near(context);

  /// What is in place of something broken may stand where nothing can open over it.
  late final bool _isOn = _hands != null && Overlay.maybeOf(context) != null;
  Marked? _marked;

  @override
  void dispose() {
    _keep(null);
    _noFocus.dispose();
    super.dispose();
  }

  void _clear() => _region.currentState?.clearSelection();

  Future<void> _selectAll() async {
    if (widget.buildAll case final buildAll?) {
      buildAll();
      await WidgetsBinding.instance.endOfFrame;
      // The texts say that they are there only after the frame that they were built in.
      await WidgetsBinding.instance.endOfFrame;
    }
    _region.currentState?.selectAll();
  }

  void _onChanged(SelectedContent? content) {
    final text = content?.plainText.trim() ?? '';
    _keep(text.isEmpty ? null : Marked(text, clear: _clear));
  }

  void _keep(Marked? marked) {
    if (_marked != null) {
      FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
      if (_hands!.marked.value == _marked) {
        _hands.marked.value = null;
      }
    }
    _marked = marked;
    if (marked != null) {
      FocusManager.instance.addEarlyKeyEventHandler(_onKey);
      _hands!.marked.value = marked;
    }
  }

  /// Comes before what has focus, which may be a field that copies too.
  KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    if (event.logicalKey == LogicalKeyboardKey.keyC && keyboard.isControlPressed != keyboard.isMetaPressed) {
      _marked!.copy();
      return KeyEventResult.handled;
    }

    if (DeskText.inUse != null && !_modifiers.contains(event.logicalKey)) {
      _clear();
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => !_isOn
      ? widget.child
      : TapRegion(
          groupId: this,
          onTapOutside: (_) => _clear(),
          child: DefaultSelectionStyle(
            selectionColor: Palette.marked,
            child: SelectableRegion(
              key: _region,
              focusNode: _noFocus,
              selectionControls: EditMenu.noHandles,
              contextMenuBuilder: (_, region) =>
                  EditMenu.ofMarked(region, marked: _marked, onSelectAll: () => unawaited(_selectAll()), group: this),
              onSelectionChanged: _onChanged,
              child: widget.child,
            ),
          ),
        );
}

/// One of several texts in a [Markable]. When more than one is copied, [end] keeps it apart from the next.
class MarkableLine extends StatefulWidget {
  const MarkableLine({super.key, this.end = '\n', required this.child});

  final String end;
  final Widget child;

  @override
  State<MarkableLine> createState() => _MarkableLineState();
}

class _MarkableLineState extends State<MarkableLine> {
  late final _delegate = _LineDelegate(widget.end);

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionContainer.maybeOf(context) == null
      ? widget.child
      : SelectionContainer(delegate: _delegate, child: widget.child);
}

class _LineDelegate extends StaticSelectionContainerDelegate {
  _LineDelegate(this.end);

  final String end;

  @override
  SelectedContent? getSelectedContent() => switch (super.getSelectedContent()) {
    SelectedContent(:final plainText) when plainText.isNotEmpty => SelectedContent(plainText: '$plainText$end'),
    final content => content,
  };
}
