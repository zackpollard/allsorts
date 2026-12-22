import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/load_view.dart';
import '../components/message_panel.dart';
import '../components/option_menu.dart';
import '../components/setting_list.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';

/// Lets someone narrow down a list. The list behind the menu follows as soon as a group is left.
Future<void> showFilterMenu(
  BuildContext context, {
  required List<FilterGroup> groups,
  required FilterChoices choices,
  required FilterOptions options,
  required ValueChanged<FilterChoices> onChanged,
}) => showPanel<void>(
  context,
  title: t('filter'),
  builder: (_) => _FilterMenu(groups: groups, initial: choices, options: options, onChanged: onChanged),
);

class _FilterMenu extends StatefulWidget {
  const _FilterMenu({required this.groups, required this.initial, required this.options, required this.onChanged});

  final List<FilterGroup> groups;
  final FilterChoices initial;
  final FilterOptions options;
  final ValueChanged<FilterChoices> onChanged;

  @override
  State<_FilterMenu> createState() => _FilterMenuState();
}

class _FilterMenuState extends State<_FilterMenu> {
  late FilterChoices _choices = widget.initial;

  void _change(FilterChoices choices) {
    setState(() => _choices = choices);
    widget.onChanged(choices);
  }

  Future<void> _open(BuildContext context, FilterGroup group) async {
    var chosen = _choices;
    await showPanel<void>(
      context,
      title: t('filter_${keyOf(group)}'),
      builder: (_) => _FilterGroupList(
        group: group,
        initial: _choices,
        options: widget.options,
        onChanged: (choices) => chosen = choices,
      ),
    );
    if (mounted && chosen != _choices) {
      _change(chosen);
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
    rows: [
      for (final group in widget.groups)
        SettingRow(
          label: t('filter_${keyOf(group)}'),
          detail: () => _describe(group),
          onSelect: (context) => _open(context, group),
        ),
      if (!_choices.isEmpty)
        SettingRow(label: t('filter_reset'), icon: AppIcons.replay, onSelect: (_) => _change(const FilterChoices())),
    ],
  );
}

class _FilterGroupList extends StatefulWidget {
  const _FilterGroupList({required this.group, required this.initial, required this.options, required this.onChanged});

  final FilterGroup group;
  final FilterChoices initial;
  final FilterOptions options;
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
          load: () => widget.options.get(widget.group),
          builder: (context, options) =>
              options.isEmpty ? MessagePanel(message: t('filter_nothing'), isFocused: true) : _list(options),
        )
      : _list([
          for (final choice in FilterChoice.of(widget.group))
            (value: choice.name, label: t('filter_is_${keyOf(choice)}')),
        ]);

  Widget _list(List<FilterOption> options) => OptionList<String>(
    isAutofocused: true,
    ticked: _choices[widget.group],
    onSelect: (option) => _toggle(option.value),
    options: [for (final option in options) Option(value: option.value, label: option.label)],
  );
}
