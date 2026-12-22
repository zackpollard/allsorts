import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import 'language_choice.dart';

/// Knows the languages by name, as soon as the server has told them. Until then there are only codes.
class LanguageNames extends StatefulWidget {
  const LanguageNames({super.key, required this.builder});

  final Widget Function(BuildContext context, Map<String, String> names) builder;

  @override
  State<LanguageNames> createState() => _LanguageNamesState();
}

class _LanguageNamesState extends State<LanguageNames> {
  Map<String, String> _names = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final logger = ServicesScope.of(context).logger;
    try {
      final all = await SessionScope.of(context).languages.getAll();
      if (mounted) {
        setState(() {
          _names = {for (final language in all) language.threeLetterISOLanguageName!: language.displayName ?? ''};
        });
      }
    } on Exception catch (error) {
      logger.debug('The languages keep their codes: $error');
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _names);
}

/// A choice of language, or of none.
SettingRow languageRow(
  Observable<String?> setting,
  Map<String, String> names, {
  required String label,
  List<Option<String>> others = const [],
}) {
  // An empty code stands for no preference, because null is what a dismissed menu returns.
  final all = [Option(value: '', label: t('no_preference')), ...others];
  return SettingRow(
    label: label,
    icon: AppIcons.language,
    setting: setting,
    detail: () {
      final code = setting.value ?? '';
      return all.where((option) => option.value == code).firstOrNull?.label ?? names[code] ?? code;
    },
    onSelect: (context) async {
      final chosen = await chooseLanguage(
        context,
        SessionScope.of(context).languages,
        title: label,
        selected: setting.value ?? '',
        others: all,
      );
      if (chosen != null) {
        setting.value = chosen.isEmpty ? null : chosen;
      }
    },
  );
}
