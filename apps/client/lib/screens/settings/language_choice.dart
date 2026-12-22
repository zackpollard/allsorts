import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../i18n.dart';
import '../../scope.dart';

/// Asks for one of the languages the server knows, after [others]. Returns null when dismissed.
Future<String?> chooseLanguage(
  BuildContext context,
  Session session, {
  required String title,
  String? selected,
  List<Option<String>> others = const [],
}) => showPanel<String>(
  context,
  title: title,
  builder: (context) => LoadView(
    load: () => session.languages.getAll(
      likely: {
        session.profile.audioLanguage.value,
        session.profile.subtitleLanguage.value,
        reading.value.language.language,
      },
    ),
    builder: (context, all) => OptionList(
      isAutofocused: true,
      selected: selected,
      onSelect: (option) => Navigator.of(context).pop(option.value),
      options: [
        ...others,
        for (final CultureDto(:threeLetterISOLanguageName, :displayName) in all)
          Option(value: threeLetterISOLanguageName!, label: displayName ?? threeLetterISOLanguageName),
      ],
    ),
  ),
);
