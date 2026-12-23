import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../theme.dart';
import 'pressable.dart';

typedef _Item = ({String name, VoidCallback? onPress});

/// What the right button of the mouse offers on a text. The keyboard has keys for all of it.
class EditMenu extends StatefulWidget {
  const EditMenu._({required this.items, required this.anchor});

  /// See [EditableText.contextMenuBuilder].
  static Widget of(BuildContext context, EditableTextState text) {
    final items = [
      for (final item in text.contextMenuButtonItems)
        if (_name(item.type) case final String name) (name: name, onPress: item.onPressed),
    ];
    if (items.isEmpty) {
      return const SizedBox.shrink();
    }

    // Everything is drawn on a canvas that is scaled to the window, and the click is where it is in the window.
    final canvas = Overlay.of(text.context, rootOverlay: true).context.findRenderObject()! as RenderBox;
    return EditMenu._(items: items, anchor: canvas.globalToLocal(text.contextMenuAnchors.primaryAnchor));
  }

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

  @override
  State<EditMenu> createState() => _EditMenuState();
}

class _EditMenuState extends State<EditMenu> {
  static const _width = 190.0;

  int? _pointed;

  @override
  Widget build(BuildContext context) => CustomSingleChildLayout(
    delegate: DesktopTextSelectionToolbarLayoutDelegate(anchor: widget.anchor),
    child: TextFieldTapRegion(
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
