/// The names to list: those that start with [first], or those that come before [before].
typedef NameRange = ({String? first, String? before});

/// Stands for names that start with something else than a letter.
const _notALetter = '#';

/// The names that go with one of the letters beside a list. All of them without a [letter].
NameRange namesWith(String? letter) =>
    letter == _notALetter ? (first: null, before: 'A') : (first: letter, before: null);
