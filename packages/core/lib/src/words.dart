final _signs = RegExp(r'[^\p{L}\p{N}\s]', unicode: true);

List<String> _wordsIn(String text) =>
    text.toLowerCase().replaceAll(_signs, '').split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();

/// Whether each word that someone [typed] begins one in [texts]. Capitals do not count, nor do signs: "wifi" finds "Wi-Fi".
bool hasWords(Iterable<String> texts, String typed) {
  final words = texts.expand(_wordsIn).toSet();
  return _wordsIn(typed).every((start) => words.any((word) => word.startsWith(start)));
}
