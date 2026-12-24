/// The letters behind the ones with something on, below or through them, and those that are two in one.
const _plainLetters = {
  'a': 'àáâãäåāăąǎạảấầẩẫậắằẳẵặ',
  'ae': 'æǽ',
  'c': 'çćĉċč',
  'd': 'ďđð',
  'e': 'èéêëēĕėęěẹẻẽếềểễệ',
  'g': 'ĝğġģǧ',
  'h': 'ĥħ',
  'i': 'ìíîïĩīĭįıǐỉị',
  'j': 'ĵ',
  'k': 'ķ',
  'l': 'ĺļľŀł',
  'n': 'ñńņňŋ',
  'o': 'òóôõöøōŏőơǒọỏốồổỗộớờởỡợ',
  'oe': 'œ',
  'r': 'ŕŗř',
  's': 'śŝşšș',
  'ss': 'ß',
  't': 'ţťŧț',
  'th': 'þ',
  'u': 'ùúûüũūŭůűųưǔụủứừửữự',
  'w': 'ŵẁẃẅ',
  'y': 'ýÿŷỳỵỷỹ',
  'z': 'źżž',
};
final _plain = {
  for (final MapEntry(key: plain, value: letters) in _plainLetters.entries)
    for (final letter in letters.runes) letter: plain,
};

/// Accents that are characters of their own, behind the letter they belong to.
final _accents = RegExp('[\u0300-\u036f]');
final _apostrophes = RegExp("['’`]");
final _unspoken = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
final _article = RegExp('^(the|an|a) (?=.)');

/// In small letters and without accents, as names are sorted.
String plainName(String name) => [
  for (final letter in name.toLowerCase().replaceAll(_accents, '').runes) _plain[letter] ?? String.fromCharCode(letter),
].join();

/// The words that can be heard when someone says a name. Nobody says its accents and signs, or is sure of its article.
String spokenName(String name) => plainName(
  name,
).replaceAll(_apostrophes, '').replaceAll('&', ' and ').replaceAll(_unspoken, ' ').trim().replaceFirst(_article, '');
