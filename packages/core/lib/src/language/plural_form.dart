/// The forms a noun can take after a number. No language has them all.
enum PluralForm { zero, one, two, few, many, other }

/// Which form [language] uses after a whole number, by the rules of Unicode's language data.
PluralForm pluralForm(String language, int count) {
  final last = count % 10;
  final lastTwo = count % 100;
  final isTeen = lastTwo >= 11 && lastTwo <= 19;
  return switch (language) {
    'id' || 'ja' || 'ko' || 'ms' || 'th' || 'vi' || 'zh' => PluralForm.other,
    'bn' || 'fa' || 'fr' || 'hi' || 'pt' when count <= 1 => PluralForm.one,
    'bn' || 'fa' || 'fr' || 'hi' || 'pt' => PluralForm.other,
    'be' || 'ru' || 'uk' => _slavic(last, lastTwo, otherwise: PluralForm.many),
    'bs' || 'hr' || 'sr' => _slavic(last, lastTwo, otherwise: PluralForm.other),
    'pl' when count == 1 => PluralForm.one,
    'pl' when last == 1 => PluralForm.many,
    'pl' => _slavic(last, lastTwo, otherwise: PluralForm.many),
    'cs' || 'sk' when count >= 2 && count <= 4 => PluralForm.few,
    'lt' when isTeen || last == 0 => PluralForm.other,
    'lt' => last == 1 ? PluralForm.one : PluralForm.few,
    'lv' when isTeen || last == 0 => PluralForm.zero,
    'lv' || 'mk' || 'is' => last == 1 && lastTwo != 11 ? PluralForm.one : PluralForm.other,
    'ro' when count == 0 || (count > 1 && lastTwo >= 1 && lastTwo <= 19) => PluralForm.few,
    'sl' => switch (lastTwo) {
      1 => PluralForm.one,
      2 => PluralForm.two,
      3 || 4 => PluralForm.few,
      _ => PluralForm.other,
    },
    'he' when count == 2 => PluralForm.two,
    'ar' when count == 0 => PluralForm.zero,
    'ar' when count == 2 => PluralForm.two,
    'ar' when lastTwo >= 3 && lastTwo <= 10 => PluralForm.few,
    'ar' when lastTwo >= 11 => PluralForm.many,
    _ => count == 1 ? PluralForm.one : PluralForm.other,
  };
}

PluralForm _slavic(int last, int lastTwo, {required PluralForm otherwise}) {
  if (last == 1 && lastTwo != 11) {
    return PluralForm.one;
  }

  return last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14) ? PluralForm.few : otherwise;
}
