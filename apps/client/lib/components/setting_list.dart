import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../i18n.dart';
import 'option_menu.dart';

/// One line in a list of settings, showing the choice in force.
class SettingRow {
  const SettingRow({required this.label, required this.onSelect, this.detail, this.icon, this.picture, this.setting});

  /// Switches between on and off. The [about] says what it does, where the label does not.
  static SettingRow flag(Observable<bool> setting, {required String label, IconData? icon, String? about}) =>
      SettingRow(
        label: label,
        icon: icon,
        setting: setting,
        detail: () => describeFlag(isOn: setting.value, about: about),
        onSelect: (_) => setting.value = !setting.value,
      );

  static String describeFlag({required bool isOn, String? about}) => [t(isOn ? 'on' : 'off'), ?about].join('  ·  ');

  /// Opens a menu of choices. What is to know about one of them, [explain] says there.
  static SettingRow choice<T>(
    Observable<T> setting, {
    required String label,
    required List<T> choices,
    required String Function(T value) describe,
    String? Function(T value)? explain,
    IconData? icon,
  }) => SettingRow(
    label: label,
    icon: icon,
    setting: setting,
    detail: () => describe(setting.value),
    onSelect: (context) =>
        choose(context, setting, label: label, choices: choices, describe: describe, explain: explain),
  );

  static Future<void> choose<T>(
    BuildContext context,
    Observable<T> setting, {
    required String label,
    required List<T> choices,
    required String Function(T value) describe,
    String? Function(T value)? explain,
  }) async {
    // Options wrap the value, because null can be a choice and is also what a dismissed menu returns.
    final options = [
      for (final choice in choices) Option(value: (choice,), label: describe(choice), detail: explain?.call(choice)),
    ];
    final chosen = await showOptions(context, title: label, selected: (setting.value,), options: options);
    if (chosen != null) {
      setting.value = chosen.value.$1;
    }
  }

  /// The same among settings of other pages: it says that it is one of [page].
  SettingRow named(String page) => SettingRow(
    label: label,
    icon: icon,
    picture: picture,
    setting: setting,
    detail: () => [page, ?detail?.call()].join('  ·  '),
    onSelect: onSelect,
  );

  final String label;
  final IconData? icon;

  /// Shown instead of an icon.
  final Widget? picture;
  final String Function()? detail;
  final FutureOr<void> Function(BuildContext context) onSelect;

  /// The row shows its new state when this changes.
  final Observable<Object?>? setting;
}

/// Settings under each other, always showing what is in force.
class SettingList extends StatefulWidget {
  const SettingList({super.key, required this.rows, this.focusNode, this.search});

  final List<SettingRow> rows;
  final FocusNode? focusNode;

  /// See [OptionList.search].
  final String? search;

  @override
  State<SettingList> createState() => _SettingListState();
}

class _SettingListState extends State<SettingList> {
  List<void Function()> _stops = const [];

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(SettingList old) {
    super.didUpdateWidget(old);
    _stop();
    _listen();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _listen() => _stops = [
    for (final row in widget.rows)
      if (row.setting case final Observable<Object?> setting) setting.listen((_) => setState(() {})),
  ];

  void _stop() {
    for (final stop in _stops) {
      stop();
    }
  }

  @override
  Widget build(BuildContext context) => OptionList<int>(
    focusNode: widget.focusNode,
    isAutofocused: true,
    search: widget.search,
    onSelect: (option) => widget.rows[option.value].onSelect(context),
    options: [
      for (final (index, row) in widget.rows.indexed)
        Option(value: index, label: row.label, detail: row.detail?.call(), icon: row.icon, picture: row.picture),
    ],
  );
}
