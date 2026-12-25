import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import 'language_choice.dart';
import 'settings_page.dart';

/// Knows the languages by name, as soon as the server has told them. Until then there are only codes. Builds again
/// when one of [settings] changes.
class LanguageNames extends StatefulWidget {
  const LanguageNames({super.key, required this.settings, this.isShown = true, required this.builder});

  final List<Observable<Object?>> settings;

  /// Whether there is one to be seen. The server is not asked for their names before.
  final bool isShown;
  final Widget Function(BuildContext context, Map<String, String> names) builder;

  @override
  State<LanguageNames> createState() => _LanguageNamesState();
}

class _LanguageNamesState extends State<LanguageNames> {
  Map<String, String> _names = const {};
  bool _isAsked = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(LanguageNames old) {
    super.didUpdateWidget(old);
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_isAsked || !widget.isShown) {
      return;
    }

    _isAsked = true;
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
  Widget build(BuildContext context) =>
      ObserveAll(widget.settings, builder: (context) => widget.builder(context, _names));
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
        SessionScope.of(context),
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

/// Leads to the languages that are looked for when a video does not have the [first]. Null as long as that is not a
/// language of someone's own.
SettingRow? otherLanguagesRow(
  String? first,
  List<Observable<String?>> others,
  Map<String, String> names, {
  required String label,
  required String Function(String language) explain,
}) {
  if (listWishes(first).isEmpty) {
    return null;
  }

  String nameOf(String code) => names[code] ?? code;
  final chosen = [for (final other in others) ?other.value];
  final places = [t('second_language'), t('third_language'), t('fourth_language')];
  return SettingRow(
    label: label,
    icon: AppIcons.language,
    detail: () => chosen.isEmpty ? t('no_preference') : chosen.map(nameOf).join(', '),
    onSelect: (context) => openSettings(
      context,
      title: label,
      text: explain(nameOf(first!)),
      rows: [for (final (index, other) in others.indexed) languageRow(other, names, label: places[index])],
    ),
  );
}
