import 'dart:math';

import 'plain_names.dart';

/// Stands for all names that do not begin with a letter.
const _notALetter = '#';
final _letter = RegExp(r'^\p{L}', unicode: true);
final _latinLetter = RegExp('^[a-z]');

/// A part of a long list that is in the order of names.
class NameGroup<T> {
  const NameGroup({required this.first, required this.last, required this.items, this.part});

  /// How the names at both ends begin, as in [plainName].
  final String first;
  final String last;

  /// Counted from 1, where so many begin the same that they need several groups.
  final int? part;
  final List<T> items;

  /// Such as `S`, `Sa – Sh` or `S (2)`.
  String get label {
    final names = {_capitalize(first), _capitalize(last)}.join(' – ');
    return part == null ? names : '$names ($part)';
  }

  static String _capitalize(String start) {
    final letters = [for (final letter in start.runes) String.fromCharCode(letter)];
    return [letters.first.toUpperCase(), ...letters.skip(1)].join().trimRight();
  }
}

/// Cuts a list that is in the order of names into a group for each letter, and a letter with more than [limit] into
/// several. Other scripts have many more letters than ours, so theirs share groups.
List<NameGroup<T>> groupByName<T>(Iterable<T> items, {required String Function(T item) nameOf, required int limit}) {
  final groups = <NameGroup<T>>[];
  final others = <NameGroup<T>>[];
  void finishOthers() {
    groups.addAll(_join(others, limit: limit));
    others.clear();
  }

  final named = [for (final item in items) (name: plainName(nameOf(item)).trim(), item: item)];
  for (final MapEntry(key: start, value: found) in _sortOut(named, length: 1).entries) {
    final divided = _divide(start, found, limit: limit);
    if (start == _notALetter || _latinLetter.hasMatch(start)) {
      finishOthers();
      groups.addAll(divided);
    } else {
      others.addAll(divided);
    }
  }
  finishOthers();
  return groups;
}

/// The group that began with [first], or the one where such names are by now. There has to be one at least.
NameGroup<T> findGroup<T>(List<NameGroup<T>> groups, String first, {int part = 1}) {
  final found = [...groups.where((group) => group.first == first)];
  return found.isNotEmpty
      ? found[min(max(part, 1), found.length) - 1]
      : groups.lastWhere((group) => group.first.compareTo(first) <= 0, orElse: () => groups.first);
}

typedef _Named<T> = ({String name, T item});

/// By how the names begin.
Map<String, List<_Named<T>>> _sortOut<T>(List<_Named<T>> named, {required int length}) {
  final found = <String, List<_Named<T>>>{};
  for (final one in named) {
    final start = _letter.hasMatch(one.name) ? String.fromCharCodes(one.name.runes.take(length)) : _notALetter;
    (found[start] ??= []).add(one);
  }
  return found;
}

List<NameGroup<T>> _divide<T>(String start, List<_Named<T>> named, {required int limit}) {
  if (named.length <= limit) {
    return [_group(start, named)];
  }

  final parts = _sortOut(named, length: start.runes.length + 1);
  if (parts.length == 1 && parts.containsKey(start)) {
    // They are all called the same, or there are no letters to go by.
    return [
      for (var from = 0; from < named.length; from += limit)
        _group(start, named.sublist(from, min(from + limit, named.length)), part: from ~/ limit + 1),
    ];
  }

  return _join([
    for (final MapEntry(key: start, value: part) in parts.entries) ..._divide(start, part, limit: limit),
  ], limit: limit);
}

/// Puts neighbours together for as long as they fit in one group.
List<NameGroup<T>> _join<T>(List<NameGroup<T>> groups, {required int limit}) {
  final joined = <NameGroup<T>>[];
  for (final group in groups) {
    final before = joined.lastOrNull;
    final isFitting = before != null && before.items.length + group.items.length <= limit;
    if (!isFitting || before.part != null || group.part != null) {
      joined.add(group);
      continue;
    }

    joined.last = NameGroup(first: before.first, last: group.last, items: [...before.items, ...group.items]);
  }
  return joined;
}

NameGroup<T> _group<T>(String start, List<_Named<T>> named, {int? part}) =>
    NameGroup(first: start, last: start, items: [for (final one in named) one.item], part: part);
