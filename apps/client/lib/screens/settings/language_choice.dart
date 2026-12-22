import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/option_menu.dart';

/// Asks for one of the languages the server knows, after [others]. Returns null when dismissed.
Future<String?> chooseLanguage(
  BuildContext context,
  Languages languages, {
  required String title,
  String? selected,
  List<Option<String>> others = const [],
}) => showPanel<String>(
  context,
  title: title,
  builder: (context) => LoadView(
    load: languages.getAll,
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
