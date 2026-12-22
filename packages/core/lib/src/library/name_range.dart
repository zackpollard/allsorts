/// The names to list: those that start with [first], or those that come before [before].
typedef NameRange = ({String? first, String? before});

/// Stands for names that start with something else than a letter.
const _notALetter = '#';

/// The names that go with one of the letters beside a list. All of them without a [letter].
NameRange namesWith(String? letter) =>
    letter == _notALetter ? (first: null, before: 'A') : (first: letter, before: null);

/// Where the names with a letter start in a whole list in the order of names. Without any, that is where they would be.
///
/// [count] asks how many there are of some names, with everything else as in that list.
Future<int> placeOfLetter(
  String letter, {
  required bool isAscending,
  required Future<int> Function(NameRange names) count,
}) async {
  final before = letter == _notALetter ? 0 : await count((first: null, before: letter));
  if (isAscending) {
    return before;
  }

  final [all, own] = await Future.wait([count(namesWith(null)), count(namesWith(letter))]);
  return all - before - own;
}
