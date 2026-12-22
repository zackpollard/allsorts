import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/paged_list.dart';
import '../observable.dart';

/// The pictures of a list one after another, in its own order or shuffled.
class PhotoReel {
  PhotoReel(this.items, {int start = 0, Random? random}) : _random = random ?? Random(), position = Observable(start);

  final PagedList<BaseItemDto> items;
  final Random _random;

  /// Which picture is shown, counted from 0 in the order they are shown in.
  final Observable<int> position;

  /// Places in the list in the order they are shown. Null for the order of the list itself.
  List<int>? _order;

  /// The round after this one, once it is known.
  List<int>? _nextOrder;

  bool get isShuffled => _order != null;

  int get total => _order?.length ?? items.total ?? 0;

  /// Where in the list the picture shown is.
  int get index => _indexAt(position.value);

  BaseItemDto? get current => at(position.value);

  /// Null while it is still loading, or when there is no such picture.
  BaseItemDto? at(int position) {
    if (position < 0 || position >= total) {
      return null;
    }

    return items[_indexAt(position)];
  }

  /// Loads what the picture shown is, also when that did not work before.
  Future<void> ensure() async {
    await items.retry(index);
    if (position.value >= total && total > 0) {
      // Some were deleted since the list was made.
      move(0);
      await items.retry(index);
    }
  }

  /// Loads what the pictures before and after it are.
  Future<void> ensureBeside() => Future.wait([
    for (final position in [position.value + 1, position.value - 1])
      if (position >= 0 && position < total) items.retry(_indexAt(position)),
  ]);

  /// The picture [advance] goes to, for getting it ready in time. Null when it cannot be loaded.
  Future<BaseItemDto?> getNext() async {
    final next = switch (position.value + 1) {
      final next when next < total => _indexAt(next),
      _ when isShuffled => (_nextOrder ??= _shuffle(first: null)).first,
      _ => 0,
    };
    await items.retry(next);
    return items[next];
  }

  /// Stops at either end.
  void move(int by) => position.value = (position.value + by).clamp(0, max(0, total - 1));

  /// Goes on for as long as someone watches. A shuffled round is followed by another in a new order.
  void advance() {
    if (total < 2) {
      return;
    }

    if (position.value + 1 < total) {
      position.value++;
      return;
    }

    if (isShuffled) {
      _order = _nextOrder ?? _shuffle(first: null);
      _nextOrder = null;
    }
    position.value = 0;
  }

  /// The picture shown stays, and every other one comes once after it.
  void shuffle() {
    _order = _shuffle(first: index);
    _nextOrder = null;
    position.value = 0;
  }

  /// Begins anywhere. The list has to be loaded, or there is nothing to choose from.
  void shuffleAll() {
    position.value = _random.nextInt(max(1, total));
    shuffle();
  }

  void unshuffle() {
    final shown = index;
    _order = null;
    position.value = shown;
  }

  int _indexAt(int position) => _order?.elementAtOrNull(position) ?? position;

  List<int> _shuffle({required int? first}) {
    final last = first == null ? index : null;
    final order = [
      ?first,
      ...[
        for (var i = 0; i < (items.total ?? 0); i++)
          if (i != first) i,
      ]..shuffle(_random),
    ];
    // The same picture twice in a row would look stuck.
    if (order.first == last) {
      order
        ..removeAt(0)
        ..add(last!);
    }
    return order;
  }
}
