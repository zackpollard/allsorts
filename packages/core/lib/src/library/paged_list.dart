import 'dart:async';

import '../observable.dart';

typedef PageLoader<T> = Future<({List<T> items, int total})> Function(int start, int limit);

/// A long list that loads the pages someone actually scrolls to.
class PagedList<T> {
  PagedList({required PageLoader<T> load, required int pageSize}) : _load = load, _pageSize = pageSize;

  final PageLoader<T> _load;
  final int _pageSize;
  final _items = <int, T>{};
  final _loading = <int>{};
  final _failed = <int>{};

  /// Changes whenever a page arrives.
  final revision = Observable(0);

  /// Null until the first page arrives.
  int? get total => _total;
  int? _total;

  Exception? get failure => _failure;
  Exception? _failure;

  T? operator [](int index) => _items[index];

  /// Loads the page around [index] unless it is here, on its way, or has failed. Lists call
  /// this whenever they draw, so a failed page has to wait for [retry].
  Future<void> ensure(int index) async {
    final page = index ~/ _pageSize;
    final isPastEnd = _total != null && index >= _total!;
    final isKnown = _items.containsKey(page * _pageSize) || _failed.contains(page);
    if (index < 0 || isPastEnd || isKnown || !_loading.add(page)) {
      return;
    }

    try {
      final result = await _load(page * _pageSize, _pageSize);
      _total = result.total;
      _failure = null;
      for (final (offset, item) in result.items.indexed) {
        _items[page * _pageSize + offset] = item;
      }
    } on Exception catch (error) {
      _failure = error;
      _failed.add(page);
    } finally {
      _loading.remove(page);
    }
    revision.value++;
  }

  Future<void> retry(int index) {
    _failed.remove(index ~/ _pageSize);
    return ensure(index);
  }
}
