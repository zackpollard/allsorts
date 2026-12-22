/// The short code of a language for its codes of three letters. Some have two of those, and files use either.
const _short = {
  ...{'afr': 'af', 'alb': 'sq', 'sqi': 'sq', 'ara': 'ar', 'arm': 'hy', 'hye': 'hy', 'aze': 'az', 'baq': 'eu'},
  ...{'eus': 'eu', 'bel': 'be', 'ben': 'bn', 'bos': 'bs', 'bul': 'bg', 'bur': 'my', 'mya': 'my', 'cat': 'ca'},
  ...{'chi': 'zh', 'zho': 'zh', 'cze': 'cs', 'ces': 'cs', 'dan': 'da', 'dut': 'nl', 'nld': 'nl', 'eng': 'en'},
  ...{'est': 'et', 'fil': 'fil', 'fin': 'fi', 'fre': 'fr', 'fra': 'fr', 'geo': 'ka', 'kat': 'ka', 'ger': 'de'},
  ...{'deu': 'de', 'gle': 'ga', 'glg': 'gl', 'gre': 'el', 'ell': 'el', 'heb': 'he', 'hin': 'hi', 'hrv': 'hr'},
  ...{'hun': 'hu', 'ice': 'is', 'isl': 'is', 'ind': 'id', 'ita': 'it', 'jpn': 'ja', 'kan': 'kn', 'kaz': 'kk'},
  ...{'khm': 'km', 'kor': 'ko', 'lao': 'lo', 'lav': 'lv', 'lit': 'lt', 'mac': 'mk', 'mkd': 'mk', 'mal': 'ml'},
  ...{'mar': 'mr', 'may': 'ms', 'msa': 'ms', 'mon': 'mn', 'nob': 'nb', 'nor': 'nb', 'nno': 'nb', 'per': 'fa'},
  ...{'fas': 'fa', 'pol': 'pl', 'por': 'pt', 'rum': 'ro', 'ron': 'ro', 'rus': 'ru', 'slo': 'sk', 'slk': 'sk'},
  ...{'slv': 'sl', 'spa': 'es', 'srp': 'sr', 'swa': 'sw', 'swe': 'sv', 'tam': 'ta', 'tel': 'te', 'tha': 'th'},
  ...{'tur': 'tr', 'ukr': 'uk', 'urd': 'ur', 'uzb': 'uz', 'vie': 'vi', 'wel': 'cy', 'cym': 'cy', 'zul': 'zu'},
  'no': 'nb',
  'nn': 'nb',
};

/// What files write when they do not know.
const _unknown = {'', 'und', 'unk', 'mis', 'zxx'};

/// The server's own name for the language a film was made in.
const originalLanguage = 'OriginalLanguage';

/// One and the same code for a language, however a file, a server or a TV writes it: `ger`, `deu` and `de-AT` are all
/// `de`. Null for one that nobody knows.
String? shortLanguage(String? code) {
  final language = code?.toLowerCase().split(RegExp('[-_]')).first ?? '';
  return _unknown.contains(language) ? null : _short[language] ?? language;
}
