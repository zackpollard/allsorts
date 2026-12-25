import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import 'playback_director.dart';

/// The files of a film after its first one, and with which of them to begin.
typedef FilmParts = ({List<BaseItemDto> files, int start});

/// As much of a long list as fits a queue, with the one to start at in the middle where that is possible.
(List<T> part, int index) takeAround<T>(List<T> all, int index, {int limit = queueLimit}) {
  final first = min(max(0, index - limit ~/ 2), max(0, all.length - limit));
  return ([...all.skip(first).take(limit)], index - first);
}

class QueueEntry {
  const QueueEntry({required this.id, required this.item});

  /// The same song can be in a queue twice, so entries have names of their own.
  final String id;
  final BaseItemDto item;

  /// The same entry, also when more is known about its item by now.
  @override
  bool operator ==(Object other) => other is QueueEntry && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

extension RepeatOrder on RepeatMode {
  /// What it is once someone has pressed the button for it.
  RepeatMode get after => switch (this) {
    RepeatMode.repeatNone => RepeatMode.repeatAll,
    RepeatMode.repeatAll => RepeatMode.repeatOne,
    _ => RepeatMode.repeatNone,
  };
}

class QueueState {
  const QueueState({
    this.entries = const [],
    this.index = 0,
    this.repeat = RepeatMode.repeatNone,
    this.order = PlaybackOrder.defaultValue,
  });

  final List<QueueEntry> entries;
  final int index;
  final RepeatMode repeat;
  final PlaybackOrder order;

  bool get isShuffled => order == PlaybackOrder.shuffle;

  QueueEntry? get current => entries.elementAtOrNull(index);

  /// What plays after this one ends, which with repeat may be the same again.
  QueueEntry? get next => repeat == RepeatMode.repeatOne ? current : after;

  /// What Next goes to when pressed.
  QueueEntry? get after =>
      entries.elementAtOrNull(index + 1) ?? (repeat == RepeatMode.repeatAll ? entries.firstOrNull : null);

  QueueEntry? get before =>
      index > 0 ? entries[index - 1] : (repeat == RepeatMode.repeatAll ? entries.lastOrNull : null);

  /// Whether [others] are the entries in here, in this order. What is known about their items does not count.
  bool hasEntries(List<QueueEntry>? others) =>
      identical(others, entries) ||
      (others?.length == entries.length && entries.indexed.every((entry) => entry.$2 == others![entry.$1]));

  /// Whether nothing is different that others see of a queue.
  bool isLike(QueueState other) =>
      index == other.index && repeat == other.repeat && order == other.order && hasEntries(other.entries);
}

/// What plays now and what comes after it. Knows nothing about playing.
class PlayQueue {
  PlayQueue({Random? random}) : _random = random ?? Random();

  final Random _random;
  final state = Observable(const QueueState());

  /// While set, the queue is not ours to change. Changes are asked for, and arrive through [adopt].
  PlaybackDirector? director;
  int _names = 0;
  bool _isAdopted = false;

  /// Goes up with each new queue, so that what was taken out of one never gets into another.
  int _queues = 0;

  /// Goes up with each new shuffled order, in which the places of an earlier one say nothing.
  int _shuffles = 0;

  /// Someone else decides what is in it, so nothing may be added on our own account.
  bool get isAdopted => _isAdopted;

  /// The entries as they were added, to go back to when shuffling ends.
  List<QueueEntry> _ordered = const [];

  void replace(List<BaseItemDto> items, {int start = 0, bool isShuffled = false}) {
    _isAdopted = false;
    _queues++;
    _ordered = _name(items);
    _set(entries: _ordered, index: start, repeat: RepeatMode.repeatNone, order: PlaybackOrder.defaultValue);
    if (isShuffled) {
      setOrder(PlaybackOrder.shuffle);
    }
  }

  /// Takes over a queue that has names already, such as that of a group watching together.
  void adopt(List<QueueEntry> entries, {required int index, RepeatMode? repeat, PlaybackOrder? order}) {
    _isAdopted = true;
    _queues++;
    _ordered = [...entries];
    _set(entries: _ordered, index: index, repeat: repeat, order: order);
  }

  /// Goes to the end. Or, where the queue is shuffled and it [isMixedIn], anywhere after the current one. Returns the new
  /// entries, of which a [director] knows nothing yet.
  List<QueueEntry> add(List<BaseItemDto> items, {bool isMixedIn = false}) {
    if (director case final PlaybackDirector director) {
      unawaited(director.add(items, isNext: false));
      return const [];
    }

    final added = _name(items);
    final QueueState(:entries, :index, :order) = state.value;
    if (!isMixedIn || order != PlaybackOrder.shuffle) {
      return _append(added);
    }

    final mixed = [...entries];
    for (final entry in added) {
      mixed.insert(_drawPlace(after: index, count: mixed.length), entry);
    }
    _ordered = [..._ordered, ...added];
    _set(entries: mixed);
    return added;
  }

  /// Plays right after the current one, also when shuffled. Returns the new entries, of which a
  /// [director] knows nothing yet.
  List<QueueEntry> addNext(List<BaseItemDto> items) {
    if (director case final PlaybackDirector director) {
      unawaited(director.add(items, isNext: true));
      return const [];
    }

    final current = state.value.current;
    final added = _name(items);
    if (current == null) {
      return _append(added);
    }

    _ordered = [..._ordered]..insertAll(_ordered.indexOf(current) + 1, added);
    _set(entries: [...state.value.entries]..insertAll(state.value.index + 1, added));
    return added;
  }

  /// Goes in front of the current one, which stays the current one. Returns the new entries.
  List<QueueEntry> addBefore(List<BaseItemDto> items) {
    final current = state.value.current;
    final added = _name(items);
    if (current == null) {
      return _append(added);
    }

    _ordered = [..._ordered]..insertAll(_ordered.indexOf(current), added);
    _keep(current, [...state.value.entries]..insertAll(state.value.index, added));
    return added;
  }

  /// Goes in front of everything. Returns the new entries.
  List<QueueEntry> addFirst(List<BaseItemDto> items) {
    final current = state.value.current;
    final added = _name(items);
    if (current == null) {
      return _append(added);
    }

    _ordered = [...added, ..._ordered];
    _keep(current, [...added, ...state.value.entries]);
    return added;
  }

  /// The one playing stays. Skip it to be rid of it.
  void remove(String id) {
    if (director case final PlaybackDirector director) {
      return unawaited(director.remove(id));
    }

    final current = state.value.current;
    if (current == null || current.id == id) {
      return;
    }

    _ordered = [..._ordered.where((entry) => entry.id != id)];
    _keep(current, [...state.value.entries.where((entry) => entry.id != id)]);
  }

  /// As [remove]. Returns what puts it back where it was, as long as there is this queue: after another shuffle that is
  /// anywhere among those to come, and without one its place in the original order. Null where a [director] decides,
  /// who only ever puts something at the end, and for the one playing.
  void Function()? takeOut(String id) {
    final QueueState(:entries, :current) = state.value;
    final place = entries.indexWhere((entry) => entry.id == id);
    final orderedPlace = _ordered.indexWhere((entry) => entry.id == id);
    remove(id);
    if (director != null || place < 0 || current?.id == id) {
      return null;
    }

    final entry = entries[place];
    final (queue, shuffle) = (_queues, _shuffles);
    return () => queue == _queues
        ? _putBack(entry, place: shuffle == _shuffles ? place : null, orderedPlace: orderedPlace)
        : null;
  }

  /// Without a [place] in the shuffled order it gets a new one.
  void _putBack(QueueEntry entry, {required int? place, required int orderedPlace}) {
    final QueueState(:entries, :index, :current, :isShuffled) = state.value;
    if (current == null || entries.any((other) => other.id == entry.id)) {
      return;
    }

    final count = entries.length;
    final here = isShuffled ? place ?? _drawPlace(after: index, count: count) : orderedPlace;
    _ordered = [..._ordered]..insert(min(orderedPlace, _ordered.length), entry);
    _keep(current, [...entries]..insert(min(here, count), entry));
  }

  /// Any place that one more entry can have after the one at [after], where there are [count] now.
  int _drawPlace({required int after, required int count}) => after + 1 + _random.nextInt(count - after);

  /// Takes away everything but the one playing.
  void keepCurrent() {
    if (director case final PlaybackDirector director) {
      return unawaited(director.keepCurrent());
    }

    if (state.value.current case final QueueEntry current) {
      _ordered = [current];
      _keep(current, _ordered);
    }
  }

  void move(String id, int to) {
    if (director case final PlaybackDirector director) {
      return unawaited(director.move(id, to));
    }

    final entries = [...state.value.entries];
    final from = entries.indexWhere((entry) => entry.id == id);
    final current = state.value.current;
    if (from < 0 || current == null) {
      return;
    }

    entries.insert(to.clamp(0, entries.length - 1), entries.removeAt(from));
    if (state.value.order != PlaybackOrder.shuffle) {
      _ordered = entries;
    }
    _keep(current, entries);
  }

  /// Takes in what became known about items since, such as who likes them. [change] returns the others as they are.
  void update(BaseItemDto Function(BaseItemDto item) change) {
    final changed = <String, QueueEntry>{};
    for (final entry in _ordered) {
      final item = change(entry.item);
      if (!identical(item, entry.item)) {
        changed[entry.id] = QueueEntry(id: entry.id, item: item);
      }
    }
    if (changed.isEmpty) {
      return;
    }

    List<QueueEntry> renew(List<QueueEntry> entries) => [for (final entry in entries) changed[entry.id] ?? entry];
    _ordered = renew(_ordered);
    _set(entries: renew(state.value.entries));
  }

  bool goTo(QueueEntry? entry) {
    final index = state.value.entries.indexWhere((other) => other.id == entry?.id);
    if (index < 0) {
      return false;
    }

    _set(index: index);
    return true;
  }

  void setRepeat(RepeatMode repeat) {
    if (director case final PlaybackDirector director) {
      return unawaited(director.setRepeat(repeat));
    }

    _set(repeat: repeat);
  }

  void toggleShuffle() => setOrder(state.value.isShuffled ? PlaybackOrder.defaultValue : PlaybackOrder.shuffle);

  /// When shuffled the one playing comes first, then the rest in a new order.
  void setOrder(PlaybackOrder order) {
    if (director case final PlaybackDirector director) {
      return unawaited(director.setOrder(order));
    }

    final current = state.value.current;
    if (current == null || order == state.value.order) {
      return;
    }

    final isShuffled = order == PlaybackOrder.shuffle;
    if (isShuffled) {
      _shuffles++;
    }
    final entries = isShuffled
        ? [current, ..._ordered.where((entry) => entry.id != current.id).toList()..shuffle(_random)]
        : _ordered;
    _set(entries: entries, index: entries.indexWhere((entry) => entry.id == current.id), order: order);
  }

  void clear() {
    _isAdopted = false;
    _queues++;
    _ordered = const [];
    state.value = const QueueState();
  }

  List<QueueEntry> _append(List<QueueEntry> added) {
    _ordered = [..._ordered, ...added];
    _set(entries: [...state.value.entries, ...added]);
    return added;
  }

  void _keep(QueueEntry current, List<QueueEntry> entries) =>
      _set(entries: entries, index: entries.indexWhere((entry) => entry.id == current.id));

  List<QueueEntry> _name(List<BaseItemDto> items) => [
    for (final item in items) QueueEntry(id: 'entry${_names++}', item: item),
  ];

  void _set({List<QueueEntry>? entries, int? index, RepeatMode? repeat, PlaybackOrder? order}) {
    final old = state.value;
    state.value = QueueState(
      entries: List.unmodifiable(entries ?? old.entries),
      index: index ?? old.index,
      repeat: repeat ?? old.repeat,
      order: order ?? old.order,
    );
  }
}
