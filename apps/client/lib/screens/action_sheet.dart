import 'package:flutter/widgets.dart';

import '../components/button_row.dart';
import '../components/button_tiles.dart';
import '../components/option_menu.dart';
import '../components/panel.dart';
import '../components/section_column.dart';
import '../components/single_stop.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import 'item_menu.dart';

/// What something is, what people do with it all the time, and the rest below that. The one thing that most want stays at
/// its foot. It closes with what was chosen.
class ActionSheet extends StatefulWidget {
  const ActionSheet({super.key, required this.heading, required this.actions});

  final Widget heading;
  final List<ItemAction> actions;

  @override
  State<ActionSheet> createState() => _ActionSheetState();
}

class _ActionSheetState extends State<ActionSheet> {
  static const _mostTiles = 4;
  static const _rowHeight = 56.0;
  static const _inset = 8.0;

  final _list = FocusNode();
  final _main = FocusNode();

  @override
  void dispose() {
    _list.dispose();
    _main.dispose();
    super.dispose();
  }

  void _choose(ItemAction action) => Navigator.of(context).pop(action);

  bool _onPress(RemotePress press) {
    final next = switch (press.key) {
      RemoteKey.up when _main.hasFocus => _list,
      RemoteKey.down when _list.hasFocus && _main.context != null => _main,
      _ => null,
    };
    next?.requestFocus();
    return next != null;
  }

  @override
  Widget build(BuildContext context) {
    final ActionSheet(:heading, :actions) = widget;
    final main = actions.where((action) => action.isMain).firstOrNull;
    final quick = {...actions.where((action) => action.word != null).take(_mostTiles)};
    final others = [
      for (final action in actions)
        if (action != main && !quick.contains(action)) action,
    ];
    return RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: Panel(
        title: null,
        foot: main == null ? null : _buildMain(main),
        child: SectionColumn(
          firstNode: _list,
          isAutofocused: main == null,
          isOpenEnded: main != null,
          sections: [
            Section.flowing(id: 'heading', canFocus: false, builder: (_, {required isAutofocused}) => heading),
            if (quick.isNotEmpty)
              Section.flowing(
                id: 'quick',
                builder: (node, {required isAutofocused}) => _buildQuick(quick, node, isAutofocused: isAutofocused),
              ),
            for (final (index, action) in others.indexed)
              Section.flowing(
                id: _idOf(others, index),
                isRow: true,
                builder: (node, {required isAutofocused}) => _buildRow(action, node, isAutofocused: isAutofocused),
              ),
          ],
        ),
      ),
    );
  }

  /// They go by their name, so the highlight stays on one when others come in before it. Two artists may have the same.
  static String _idOf(List<ItemAction> actions, int index) {
    final name = actions[index].label;
    return actions.take(index).any((other) => other.label == name) ? '$name $index' : name;
  }

  Widget _buildMain(ItemAction action) => SingleStop(
    focusNode: _main,
    isAutofocused: true,
    onSelect: () => _choose(action),
    builder: (context, {required isFocused}) =>
        BroadButton(icon: Icon(action.icon), label: action.label, isFocused: isFocused || Hands.areFingers(context)),
  );

  Widget _buildQuick(Iterable<ItemAction> actions, FocusNode node, {required bool isAutofocused}) => Padding(
    padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 8),
    child: ButtonRow(
      kind: RowKind.actions,
      focusNode: node,
      isAutofocused: isAutofocused,
      actions: [
        for (final action in actions)
          RowAction(
            label: action.label,
            word: action.word,
            icon: action.icon,
            isOn: action.isOn,
            onSelect: () => _choose(action),
          ),
      ],
    ),
  );

  Widget _buildRow(ItemAction action, FocusNode node, {required bool isAutofocused}) => SingleStop(
    focusNode: node,
    isAutofocused: isAutofocused,
    onSelect: () => _choose(action),
    builder: (context, {required isFocused}) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _rowHeight),
      child: OptionRow(
        option: Option(value: action, label: action.label, detail: action.detail, icon: action.icon),
        isFocused: isFocused,
        isSelected: false,
        isWrapping: true,
      ),
    ),
  );
}
