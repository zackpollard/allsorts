/// How the time of day is written.
enum ClockFormat { automatic, hours24, hours12 }

/// What comes first in a written date.
enum DateOrder { automatic, dayFirst, monthFirst, yearFirst }

const _rightToLeft = {'ar', 'fa', 'he', 'ur'};
const _yearFirst = {'hu', 'ja', 'ko', 'lt', 'mn', 'zh'};
const _monthFirstCountries = {'CA', 'PH', 'US'};
const _twelveHourCountries = {
  ...{'AU', 'BD', 'CA', 'CO', 'EG', 'IN', 'JO', 'MY'},
  ...{'NZ', 'PH', 'PK', 'SA', 'US'},
};

/// Codes a TV may use for a language we know by another one.
const _aliases = {'in': 'id', 'iw': 'he', 'nn': 'nb', 'no': 'nb', 'tl': 'fil'};
const _traditionalChinese = {'HK', 'MO', 'TW'};

/// A language, and where it is spoken or how it is written when that is known, such as `pt-BR` or `zh-Hant`.
class LanguageTag {
  const LanguageTag({required this.language, this.script, this.country});

  /// Accepts `pt-BR`, `pt_BR` and `zh-Hant-TW`.
  factory LanguageTag.parse(String tag) {
    final [language, ...rest] = tag.split(RegExp('[-_]'));
    final code = language.toLowerCase();
    return LanguageTag(
      language: _aliases[code] ?? code,
      script: rest.where((part) => part.length == 4).firstOrNull,
      country: rest.where((part) => part.length == 2).firstOrNull?.toUpperCase(),
    );
  }

  final String language;
  final String? script;
  final String? country;

  @override
  bool operator ==(Object other) =>
      other is LanguageTag && language == other.language && script == other.script && country == other.country;

  @override
  int get hashCode => Object.hash(language, script, country);

  bool get isRightToLeft => _rightToLeft.contains(language);

  bool get usesTwelveHours => _twelveHourCountries.contains(country);

  DateOrder get dateOrder {
    if (_yearFirst.contains(language)) {
      return DateOrder.yearFirst;
    }

    return language == 'en' && _monthFirstCountries.contains(country) ? DateOrder.monthFirst : DateOrder.dayFirst;
  }

  /// Chinese is written in two ways, and a TV may only say where it is.
  String? get _writing =>
      language == 'zh' ? script ?? (_traditionalChinese.contains(country) ? 'Hant' : 'Hans') : script;

  /// How well a text in [other] serves someone who reads this. Null when it does not.
  int? _closeness(LanguageTag other) {
    if (language != other.language || _writing != other._writing) {
      return null;
    }

    return country == other.country ? 2 : (other.country == null ? 1 : 0);
  }
}

/// The best of the languages we have for someone who asks for [wanted], or null when none will do.
String? matchLanguage(String wanted, Iterable<String> available) {
  final tag = LanguageTag.parse(wanted);
  String? best;
  var closest = -1;
  for (final candidate in available) {
    final closeness = tag._closeness(LanguageTag.parse(candidate));
    if (closeness != null && closeness > closest) {
      best = candidate;
      closest = closeness;
    }
  }
  return best;
}
