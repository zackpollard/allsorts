import 'dart:async';

import '../constants.dart';
import '../observable.dart';

typedef PageLoader<T> = Future<({List<T> items, int total})> Function(int start, int limit);

/// A long list that loads the pages someone actually scrolls to.
class PagedList<T> {
  PagedList({required PageLoader<T> load, required int pageSize}) : _load = load, _pageSize = pageSize;

  final PageLoader<T> _load;
  final int _pageSize;
  final _items = <int, T>{};

  /// Pages that are as new as they get. Others may still be here, until their new version arrives.
  final _fresh = <int>{};

  /// Answers from before the last [refresh] do not count as fresh.
  int _version = 0;
  final _loading = <int, Future<void>>{};
  final _failed = <int>{};

  /// Changes whenever a page arrives.
  final revision = Observable(0);

  /// Null until the first page arrives.
  int? get total => _total;
  int? _total;

  Exception? get failure => _failure;
  Exception? _failure;

  T? operator [](int index) => _items[index];

  /// Loads everything again as it is drawn. What is on screen stays there until then.
  void refresh() {
    _fresh.clear();
    _failed.clear();
    _version++;
    revision.value++;
  }

  /// Loads the page around [index] unless it is here, on its way, or has failed. Lists call
  /// this whenever they draw, so a failed page has to wait for [retry].
  Future<void> ensure(int index) async {
    final page = index ~/ _pageSize;
    final isPastEnd = _total != null && index >= _total!;
    if (index < 0 || isPastEnd || _fresh.contains(page) || _failed.contains(page)) {
      return;
    }

    await (_loading[page] ??= _loadPage(page));
  }

  Future<void> _loadPage(int page) async {
    final version = _version;
    try {
      final result = await _load(page * _pageSize, _pageSize);
      _total = result.total;
      _failure = null;
      for (final (offset, item) in result.items.indexed) {
        _items[page * _pageSize + offset] = item;
      }
      if (version == _version) {
        _fresh.add(page);
      }
      _forgetFarFrom(page);
    } on Exception catch (error) {
      _failure = error;
      _failed.add(page);
    }
    unawaited(_loading.remove(page));
    revision.value++;
  }

  /// A list of thousands would fill the memory of a TV. What was dropped is loaded again on the way back.
  void _forgetFarFrom(int page) {
    if (_items.length <= keptPages * _pageSize) {
      return;
    }

    _items.removeWhere((index, _) => (index ~/ _pageSize - page).abs() > keptPages ~/ 2);
    _fresh.removeWhere((other) => (other - page).abs() > keptPages ~/ 2);
  }

  Future<void> retry(int index) {
    _failed.remove(index ~/ _pageSize);
    return ensure(index);
  }
}
