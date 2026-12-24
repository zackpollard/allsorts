import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../input/mouse.dart';
import '../theme.dart';
import 'pressable.dart';

typedef _Item = ({String name, VoidCallback? onPress});

/// What the right button of the mouse offers on a text. The keyboard has keys for all of it.
class EditMenu extends StatefulWidget {
  const EditMenu._({required this.items, required this.anchor, required this.group});

  /// See [EditableText.contextMenuBuilder].
  ///
  /// iOS has one of its own. Whoever chooses to paste there means it, and with any other iOS asks them once more.
  static Widget of(BuildContext _, EditableTextState text) => SystemContextMenu.isSupported(text.context)
      ? SystemContextMenu.editableText(editableTextState: text)
      : _on(
          text.context,
          items: text.contextMenuButtonItems,
          place: text.contextMenuAnchors.primaryAnchor,
          group: EditableText,
        );

  /// For what is [marked] in text that nobody can change. See [TapRegion.groupId] for the [group].
  static Widget ofMarked(
    SelectableRegionState text, {
    required Marked? marked,
    required VoidCallback onSelectAll,
    required Object group,
  }) => _on(
    text.context,
    items: text.contextMenuButtonItems,
    place: text.contextMenuAnchors.primaryAnchor,
    group: group,
    own: {
      if (marked != null)
        ContextMenuButtonType.copy: () {
          marked.copy();
          text.hideToolbar();
        },
      ContextMenuButtonType.selectAll: () {
        text.hideToolbar();
        onSelectAll();
      },
    },
  );

  static Widget _on(
    BuildContext text, {
    required List<ContextMenuButtonItem> items,
    required Offset place,
    required Object group,
    Map<ContextMenuButtonType, VoidCallback> own = const {},
  }) {
    final named = [
      for (final item in items)
        if (_name(item.type) case final String name) (name: name, onPress: own[item.type] ?? item.onPressed),
    ];
    if (named.isEmpty) {
      return const SizedBox.shrink();
    }

    // Everything is drawn on a canvas that is scaled to the window, and the click is where it is in the window.
    final canvas = Overlay.of(text, rootOverlay: true).context.findRenderObject()! as RenderBox;
    return EditMenu._(items: named, anchor: canvas.globalToLocal(place), group: group);
  }

  /// Nothing to drag at the ends of what is marked: that is for fingers.
  static final TextSelectionControls noHandles = _NoHandles();

  /// Null for what the system offers beside these, such as sharing.
  static String? _name(ContextMenuButtonType type) => switch (type) {
    ContextMenuButtonType.cut => t('cut'),
    ContextMenuButtonType.copy => t('copy'),
    ContextMenuButtonType.paste => t('paste'),
    ContextMenuButtonType.selectAll => t('select_all'),
    _ => null,
  };

  final List<_Item> items;
  final Offset anchor;

  /// Whatever a click on it belongs to.
  final Object group;

  @override
  State<EditMenu> createState() => _EditMenuState();
}

class _EditMenuState extends State<EditMenu> {
  static const _width = 190.0;

  int? _pointed;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  /// Whoever goes on with the keyboard is done with it. Esc does nothing else then.
  static KeyEventResult _onKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      ContextMenuController.removeAny();
    }
    return event.logicalKey == LogicalKeyboardKey.escape ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => CustomSingleChildLayout(
    delegate: DesktopTextSelectionToolbarLayoutDelegate(anchor: widget.anchor),
    child: TapRegion(
      groupId: widget.group,
      child: Container(
        width: _width,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(color: Palette.surfaceRaised, borderRadius: BorderRadius.circular(Sizes.radius)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final (index, item) in widget.items.indexed) _row(index, item)],
        ),
      ),
    ),
  );

  Widget _row(int index, _Item item) {
    final isPointed = index == _pointed;
    return MouseRegion(
      onEnter: (_) => setState(() => _pointed = index),
      onExit: (_) => setState(() => _pointed = null),
      child: Pressable(
        onPress: item.onPress,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: isPointed ? Palette.focus : null,
            borderRadius: BorderRadius.circular(Sizes.radius - 4),
          ),
          child: Text(item.name, style: TextStyles.label.copyWith(color: isPointed ? Palette.onFocus : Palette.text)),
        ),
      ),
    );
  }
}

class _NoHandles extends EmptyTextSelectionControls with TextSelectionHandleControls {}
