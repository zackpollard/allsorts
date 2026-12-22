import 'dart:convert';

import 'package:flutter/services.dart';

const fallbackLanguage = 'en';

Map<String, String> _strings = const {};

Future<void> loadStrings([String language = fallbackLanguage]) async {
  final json = jsonDecode(await rootBundle.loadString('assets/i18n/$language.json')) as Map<String, Object?>;
  _strings = json.cast<String, String>();
}

/// The text for a key, with `{name}` replaced by the value called `name`.
String t(String key, [Map<String, Object> values = const {}]) =>
    values.entries.fold(_strings[key] ?? key, (text, value) => text.replaceAll('{${value.key}}', '${value.value}'));
