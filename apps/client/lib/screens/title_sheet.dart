import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/button_tiles.dart';
import '../components/item_card.dart';
import '../components/option_menu.dart';
import '../components/panel.dart';
import '../components/question.dart';
import '../components/section_column.dart';
import '../components/single_stop.dart';
import '../format.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'item_menu.dart';

/// Asks what to do with an [item], on a page with little room. It opens at once with what the card knows, and asks the
/// server for the rest. [find] says what can be done with either. Null when it was put away.
Future<ItemAction?> showTitleSheet(
  BuildContext context,
  BaseItemDto item, {
  required List<ItemAction> Function(BaseItemDto item) find,
}) => showOver(context, (_) => TitleSheet(item: item, find: find));

/// What a title is, how far someone has come with it, what people do with it all the time, and the rest below that. The
/// one thing that most want stays at its foot.
class TitleSheet extends StatefulWidget {
  const TitleSheet({super.key, required this.item, required this.find});

  final BaseItemDto item;
  final List<ItemAction> Function(BaseItemDto item) find;

  @override
  State<TitleSheet> createState() => _TitleSheetState();
}

class _TitleSheetState extends State<TitleSheet> {
  static const _mostTiles = 4;
  static const _rowHeight = 56.0;
  static const _inset = 8.0;

  final _list = FocusNode();
  final _main = FocusNode();
  late BaseItemDto _item = widget.item;

  @override
  void initState() {
    super.initState();
    unawaited(_complete());
  }

  /// Some of it, such as whether the item may be deleted, takes a request.
  Future<void> _complete() async {
    final logger = ServicesScope.of(context).logger;
    try {
      final item = await SessionScope.of(context).library.getItem(widget.item.id!);
      if (mounted) {
        setState(() => _item = item);
      }
    } on Exception catch (error, stack) {
      logger.error('The rest of the menu did not load', error, stack);
    }
  }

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
    final actions = widget.find(_item);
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
            Section.flowing(
              id: 'title',
              canFocus: false,
              builder: (_, {required isAutofocused}) => _Title(item: _item),
            ),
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

/// The picture of an item with its name and how much of it is left.
class _Title extends StatelessWidget {
  const _Title({required this.item});

  static const _height = 72.0;

  final BaseItemDto item;

  @override
  Widget build(BuildContext context) {
    final artwork = item.isMusic ? item.poster : item.wide ?? item.poster;
    final isWide = !item.isMusic && item.wide != null;
    final size = isWide ? const Size(_height * 16 / 9, _height) : const Size.square(_height);
    final (:title, :detail) = captionAnywhere(item);
    final facts = [
      if (item.type != BaseItemKind.episode) ?detail,
      if (!item.isHolder)
        if (item.runtime case final Duration runtime) formatRuntime(runtime),
      if (item.remaining case final Duration left) formatLeft(left),
    ];
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 16, end: 16, bottom: 14),
      child: Row(
        spacing: 16,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(Sizes.radius),
            child: SizedBox.fromSize(
              size: size,
              child: ItemPicture(item: item, artwork: artwork, width: size.width),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(title, style: TextStyles.heading, maxLines: 3, overflow: TextOverflow.ellipsis),
                if (item.type == BaseItemKind.episode && detail != null)
                  Text(detail, style: TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (facts.isNotEmpty)
                  Text(facts.join('   '), style: TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
