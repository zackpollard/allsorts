/// [value], but not below [least] and else not above [most].
Duration limit(Duration value, {required Duration least, required Duration most}) {
  final capped = value > most ? most : value;
  return capped < least ? least : capped;
}
