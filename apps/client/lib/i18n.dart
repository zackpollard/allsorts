import 'dart:convert';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const fallbackLanguage = 'en';

/// How texts, dates and times are written for whoever is in front of the TV.
typedef Reading = ({
  LanguageTag language,

  /// The same with the country the TV is in, as far as anyone knows it.
  LanguageTag local,
  Map<String, String> texts,
  bool is24Hour,
  DateOrder dates,
});

final reading = Observable<Reading>((
  language: const LanguageTag(language: fallbackLanguage),
  local: const LanguageTag(language: fallbackLanguage),
  texts: const {},
  is24Hour: true,
  dates: DateOrder.dayFirst,
));

/// Names of the languages we have texts in, each in its own language. Adding one takes a file with
/// its texts and a line in `languages.json`.
Map<String, String> languageNames = const {};

final _files = <String, Map<String, String>>{};
int _attempt = 0;

/// Reads the texts as [person] wants them, or as the TV does when nobody has a say.
Future<void> loadStrings([ReadingPreferences? person]) async {
  final attempt = ++_attempt;
  languageNames = await _load('languages');
  await _load(fallbackLanguage);
  final platform = WidgetsBinding.instance.platformDispatcher;
  final device = platform.locale;
  final chosen = matchLanguage(person?.language.value ?? '', languageNames.keys);
  final language = chosen ?? matchLanguage(device.toLanguageTag(), languageNames.keys) ?? fallbackLanguage;
  final texts = await _load(language);
  if (attempt != _attempt) {
    return;
  }

  // The TV knows which country it is in, which counts as long as it speaks the same language.
  final spoken = LanguageTag.parse(device.toLanguageTag());
  final tag = LanguageTag.parse(language);
  final local = spoken.language == tag.language ? spoken : tag;
  final dates = person?.dates.value ?? DateOrder.automatic;
  reading.value = (
    language: tag,
    local: local,
    texts: texts,
    is24Hour: switch (person?.clock.value) {
      ClockFormat.hours24 => true,
      ClockFormat.hours12 => false,
      _ => platform.alwaysUse24HourFormat || !local.usesTwelveHours,
    },
    dates: dates == DateOrder.automatic ? local.dateOrder : dates,
  );
}

Future<Map<String, String>> _load(String name) async =>
    _files[name] ??= _decode(await rootBundle.load('assets/i18n/$name.json'));

/// Not through [AssetBundle.loadString], which starts an isolate for more than 50 KB. The start waits for these texts, and
/// reading them here takes less time than that.
Map<String, String> _decode(ByteData file) =>
    (utf8.decoder.fuse(json.decoder).convert(Uint8List.sublistView(file))! as Map<String, Object?>)
        .cast<String, String>();

/// The text for a key, with `{name}` replaced by the value called `name`. What has not been
/// translated yet is shown in English.
String t(String key, [Map<String, Object> values = const {}]) =>
    _fill(reading.value.texts[key] ?? _files[fallbackLanguage]?[key] ?? key, values);

/// The text for a number of things. English needs `key_one` and `key_other`, other languages may
/// need more. The number itself is `{count}`.
String plural(String key, int count) {
  final values = {'count': formatNumber(count)};
  for (final (language, texts) in [
    (reading.value.language.language, reading.value.texts),
    (fallbackLanguage, _files[fallbackLanguage] ?? const <String, String>{}),
  ]) {
    final text = texts['${key}_${pluralForm(language, count).name}'] ?? texts['${key}_${PluralForm.other.name}'];
    if (text != null) {
      return _fill(text, values);
    }
  }
  return key;
}

/// `12,345.6` the way the language writes it.
String formatNumber(num value, {int decimals = 0}) {
  final [whole, ...fraction] = value.toStringAsFixed(decimals).split('.');
  final grouped = whole.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => t('thousands_separator'));
  return [grouped, ...fraction].join(t('decimal_separator'));
}

String _fill(String text, Map<String, Object> values) =>
    values.entries.fold(text, (text, value) => text.replaceAll('{${value.key}}', '${value.value}'));
