import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';

typedef PageLoader<T> = Future<({List<T> items, int total})> Function(int start, int limit);

/// A long list that loads the pages someone actually scrolls to, and lets go of those left far behind.
class PagedList<T> {
  PagedList({required PageLoader<T> load, required int pageSize}) : _load = load, _pageSize = pageSize;

  /// For what is known already.
  PagedList.of(List<T> items)
    : _load = ((_, _) async => (items: items, total: items.length)),
      _pageSize = items.length + 1,
      _total = items.length {
    _pages[0] = items;
  }

  final PageLoader<T> _load;
  final int _pageSize;
  final _done = Future<void>.value();

  /// The page used last comes last.
  final _pages = <int, List<T>>{};

  /// Pages that are shown until their new version arrives.
  final _stale = <int>{};
  final _loading = <int, Future<void>>{};
  final _failed = <int, Exception>{};

  /// Pages on their way that nobody has looked at yet, each with its version.
  final _ahead = <(int, int)>{};

  /// The page someone is on, and the one whose neighbours have been asked for.
  int? _visited;
  int? _prepared;
  Timer? _again;

  /// Answers from before the last [refresh] come too late. Whoever waits for one gets the new version.
  int _version = 0;

  /// Changes whenever a page arrives.
  final revision = Observable(0);

  /// Null until the first page arrives.
  int? get total => _total;
  int? _total;

  Exception? get failure => _failure;
  Exception? _failure;

  T? operator [](int index) => index < 0 ? null : _pages[index ~/ _pageSize]?.elementAtOrNull(index % _pageSize);

  /// Where something is now that was at [near] before the list changed. Null when it is gone or has moved far away.
  int? find(bool Function(T item) test, {required int near}) {
    final page = near ~/ _pageSize;
    for (final candidate in [page, page - 1, page + 1]) {
      final offset = _pages[candidate]?.indexWhere(test) ?? -1;
      if (offset >= 0) {
        return candidate * _pageSize + offset;
      }
    }
    return null;
  }

  /// Loads the page around [index] unless it is here or has failed. Lists call this whenever they
  /// draw, so a failed page has to wait for [retry]. While the server cannot be reached, it only has to wait a moment.
  Future<void> ensure(int index) {
    final page = index ~/ _pageSize;
    final isPastEnd = _total != null && index >= _total!;
    if (index < 0 || (isPastEnd && !_stale.contains(page))) {
      return _done;
    }

    _ahead.remove((page, _version));
    _touch(page);
    final isKnown = _pages.containsKey(page) && !_stale.contains(page);
    return isKnown || _failed.containsKey(page) ? _done : _loading[page] ??= _loadPage(page, _version);
  }

  /// Loads the page someone has gone to, also one that has failed, and then those beside it, so that they are there
  /// before anyone gets to them.
  Future<void> visit(int index) async {
    final page = _visited = index ~/ _pageSize;
    await retry(index);
    // Nothing is prepared around a page that someone has only passed, or that does not come. Once is enough, or every
    // press would ask again for what cannot be had.
    if (page == _visited && page != _prepared && _pages.containsKey(page)) {
      _prepared = page;
      _prepare(page + 1);
      _prepare(page - 1);
    }
  }

  /// When this fails, nobody has to hear of it: whoever gets there asks again.
  void _prepare(int page) {
    final isInList = page >= 0 && page * _pageSize < _total!;
    if (isInList && ![_pages, _loading, _failed].any((pages) => pages.containsKey(page))) {
      _ahead.add((page, _version));
      _loading[page] = _loadPage(page, _version);
    }
  }

  Future<void> _loadPage(int page, int version) async {
    Exception? failure;
    try {
      final result = await _load(page * _pageSize, _pageSize);
      if (version == _version) {
        _receive(page, result.items, total: result.total);
      }
    } on Exception catch (error) {
      failure = error;
    }

    final isAwaited = !_ahead.remove((page, version));
    if (version != _version) {
      return isAwaited ? ensure(page * _pageSize) : null;
    }

    if (failure != null && isAwaited) {
      _failure = _failed[page] = failure;
      if (failure is ServerUnreachable) {
        _again ??= Timer(retryDelay, _askAgain);
      }
    }
    unawaited(_loading.remove(page));
    revision.value++;
  }

  /// Whoever still shows such a page asks for it, now that something seems to have changed. Before the first page is
  /// here there are no rows that would.
  void _askAgain() {
    _again = null;
    _failed.removeWhere((_, failure) => failure is ServerUnreachable);
    if (_total == null && revision.listenerCount > 0) {
      unawaited(ensure(0));
    }
    revision.value++;
  }

  Future<void> retry(int index) {
    _failed.remove(index ~/ _pageSize);
    return ensure(index);
  }

  /// The first [count], or all of them when there are fewer. Loads what is missing.
  Future<List<T>> take(int count) async {
    for (var start = 0; start < count && start < (_total ?? count); start += _pageSize) {
      final page = start ~/ _pageSize;
      await retry(start);
      // The answer comes to nothing when the list changed meanwhile.
      while (!_pages.containsKey(page) && start < (_total ?? count)) {
        if (_failed[page] case final Exception failure) {
          throw failure;
        }

        await ensure(start);
      }
    }
    return [for (var i = 0; i < count && i < (_total ?? 0); i++) ?this[i]];
  }

  /// Asks again for each page the next time it is looked at. What is here stays in view until then.
  void refresh() {
    _version++;
    // The first page too when there is none, because an empty list may have filled up.
    _stale
      ..add(0)
      ..addAll(_pages.keys);
    _loading.clear();
    _failed.clear();
    revision.value++;
  }

  /// Asks again, waits for the start of the new version, and throws when that does not come.
  Future<void> renew() async {
    refresh();
    await ensure(0);
    if (_failed[0] case final Exception failure) {
      throw failure;
    }
  }

  /// Takes out what is gone before a new version says so. The end of a page that others follow then has a gap, until
  /// [refresh] closes it.
  void drop(bool Function(T item) test) {
    _pages.updateAll((page, items) {
      final left = [...items.where((item) => !test(item))];
      if ((page + 1) * _pageSize >= _total!) {
        _total = _total! - (items.length - left.length);
      }
      return left;
    });
    revision.value++;
  }

  void _touch(int page) {
    if (_pages.isEmpty || _pages.keys.last == page) {
      return;
    }

    if (_pages.remove(page) case final List<T> items) {
      _pages[page] = items;
    }
  }

  void _receive(int page, List<T> items, {required int total}) {
    _total = total;
    _failure = null;
    if (_failed.isEmpty) {
      _again?.cancel();
      _again = null;
    }
    _stale.remove(page);
    _pages
      ..remove(page)
      ..[page] = items
      ..removeWhere((page, _) => page * _pageSize >= total);
    if (_pages.length > keptPages) {
      final oldest = _pages.keys.first;
      _pages.remove(oldest);
      _stale.remove(oldest);
    }
  }
}
