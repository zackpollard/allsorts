import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/button_tiles.dart';
import '../components/load_view.dart';
import '../components/message_panel.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/panel.dart';
import '../components/room.dart';
import '../components/setting_list.dart';
import '../components/sheet.dart';
import '../components/single_stop.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';

/// Lets someone narrow down a list. The list behind the menu follows as soon as a group is left. A sheet hides that list,
/// so there it says how many there will be, as far as there is a [count].
Future<void> showFilterMenu(
  BuildContext context, {
  required List<FilterGroup> groups,
  required FilterChoices choices,
  required FilterOptions options,
  ChoiceCount? count,
  required ValueChanged<FilterChoices> onChanged,
}) => _open(
  context,
  title: t('filter'),
  count: count,
  builder: (node) => _FilterMenu(
    groups: groups,
    initial: choices,
    options: options,
    count: count,
    focusNode: node,
    onChanged: onChanged,
  ),
);

/// Whether someone pressed the button that leads to what is left of the list, instead of going back.
Future<bool> _open(
  BuildContext context, {
  required String title,
  required ChoiceCount? count,
  required Widget Function(FocusNode node) builder,
}) async {
  final isDone = await Navigator.of(context).push(
    OverRoute<bool>(
      (context) => _FilterPanel(title: title, count: count, builder: builder),
      from: context,
    ),
  );
  return isDone ?? false;
}

/// A menu with the number of titles at its foot, where it is a sheet.
class _FilterPanel extends StatefulWidget {
  const _FilterPanel({required this.title, required this.count, required this.builder});

  final String title;
  final ChoiceCount? count;
  final Widget Function(FocusNode node) builder;

  @override
  State<_FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends State<_FilterPanel> {
  final _list = FocusNode();
  final _foot = FocusNode();

  @override
  void dispose() {
    _list.dispose();
    _foot.dispose();
    super.dispose();
  }

  bool get _hasFoot => widget.count != null && Room.of(context).isNarrow;

  bool _onPress(RemotePress press) {
    final next = switch (press.key) {
      RemoteKey.down when _list.hasFocus && _hasFoot => _foot,
      RemoteKey.up when _foot.hasFocus => _list,
      _ => null,
    };
    next?.requestFocus();
    return next != null;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: Panel(title: widget.title, foot: _hasFoot ? _buildFoot(widget.count!) : null, child: widget.builder(_list)),
  );

  Widget _buildFoot(ChoiceCount count) => SingleStop(
    focusNode: _foot,
    onSelect: () => Navigator.of(context).pop(true),
    builder: (context, {required isFocused}) => Observe(
      count.total,
      builder: (context, total) => BroadButton(
        label: switch (total) {
          null => t('filter_show'),
          0 => t('filter_show_none'),
          _ => plural('filter_show_titles', total),
        },
        isFocused: isFocused || Hands.areFingers(context),
      ),
    ),
  );
}

class _FilterMenu extends StatefulWidget {
  const _FilterMenu({
    required this.groups,
    required this.initial,
    required this.options,
    required this.count,
    required this.focusNode,
    required this.onChanged,
  });

  final List<FilterGroup> groups;
  final FilterChoices initial;
  final FilterOptions options;
  final ChoiceCount? count;
  final FocusNode focusNode;
  final ValueChanged<FilterChoices> onChanged;

  @override
  State<_FilterMenu> createState() => _FilterMenuState();
}

class _FilterMenuState extends State<_FilterMenu> {
  late FilterChoices _choices = widget.initial;

  /// What nobody has seen the number for, because there was none.
  FilterChoices? _uncounted;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isSeen = Room.of(context).isNarrow;
    if (_uncounted case final FilterChoices choices when isSeen) {
      // The number is part of what is being built.
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _count(choices) : null);
    }
  }

  void _change(FilterChoices choices) {
    setState(() => _choices = choices);
    widget.onChanged(choices);
  }

  void _reset() {
    _change(const FilterChoices());
    _count(_choices);
  }

  /// Nobody asks where nobody would see it, until the device is held in another way.
  void _count(FilterChoices choices) {
    final isSeen = Room.of(context).isNarrow;
    _uncounted = isSeen ? null : choices;
    isSeen ? unawaited(widget.count?.ask(choices)) : widget.count?.forget();
  }

  Future<void> _openGroup(BuildContext context, FilterGroup group) async {
    var chosen = _choices;
    final isDone = await _open(
      context,
      title: t('filter_${keyOf(group)}'),
      count: widget.count,
      builder: (node) => _FilterGroupList(
        group: group,
        initial: _choices,
        options: widget.options,
        focusNode: node,
        onChanged: (choices) {
          chosen = choices;
          _count(choices);
        },
      ),
    );
    if (!mounted) {
      return;
    }

    if (chosen != _choices) {
      _change(chosen);
    }
    if (isDone && context.mounted) {
      Navigator.of(context).pop();
    }
  }

  String _describe(FilterGroup group) {
    final chosen = group.isFromServer
        ? _choices[group]
        : FilterChoice.of(group).where(_choices.has).map((choice) => t('filter_is_${keyOf(choice)}'));
    return chosen.isEmpty ? t('any') : chosen.join(', ');
  }

  @override
  Widget build(BuildContext context) => SettingList(
    focusNode: widget.focusNode,
    rows: [
      for (final group in widget.groups)
        SettingRow(
          label: t('filter_${keyOf(group)}'),
          detail: () => _describe(group),
          onSelect: (context) => _openGroup(context, group),
        ),
      if (!_choices.isEmpty) SettingRow(label: t('filter_reset'), icon: AppIcons.replay, onSelect: (_) => _reset()),
    ],
  );
}

class _FilterGroupList extends StatefulWidget {
  const _FilterGroupList({
    required this.group,
    required this.initial,
    required this.options,
    required this.focusNode,
    required this.onChanged,
  });

  final FilterGroup group;
  final FilterChoices initial;
  final FilterOptions options;
  final FocusNode focusNode;
  final ValueChanged<FilterChoices> onChanged;

  @override
  State<_FilterGroupList> createState() => _FilterGroupListState();
}

class _FilterGroupListState extends State<_FilterGroupList> {
  late FilterChoices _choices = widget.initial;

  void _toggle(String value) {
    setState(() => _choices = _choices.toggle(widget.group, value));
    widget.onChanged(_choices);
  }

  @override
  Widget build(BuildContext context) => widget.group.isFromServer
      ? LoadView(
          focusNode: widget.focusNode,
          load: () => widget.options.get(widget.group),
          builder: (context, options) =>
              options.isEmpty ? MessagePanel(message: t('filter_nothing'), isFocused: true) : _list(options),
        )
      : _list([
          for (final choice in FilterChoice.of(widget.group))
            (value: choice.name, label: t('filter_is_${keyOf(choice)}')),
        ]);

  Widget _list(List<FilterOption> options) => OptionList<String>(
    focusNode: widget.focusNode,
    isAutofocused: true,
    ticked: _choices[widget.group],
    onSelect: (option) => _toggle(option.value),
    options: [for (final option in options) Option(value: option.value, label: option.label)],
  );
}
