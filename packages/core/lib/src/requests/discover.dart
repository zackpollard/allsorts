import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/paged_list.dart';
import '../library/shelf.dart';
import '../ports.dart';
import 'outside_item.dart';
import 'requests.dart';
import 'seerr_connection.dart';
import 'standing.dart';

/// The rows of the page of what there is elsewhere. Kept so that they are still there when someone comes back to them.
class Discover {
  Discover({
    required SeerrConnection connection,
    required Requests requests,
    required DateTime Function() now,
    required Logger logger,
  }) : _connection = connection,
       _requests = requests,
       _now = now,
       _logger = logger {
    connection.state.listen(_onState);
    requests.waiting.listen((_) => _onCount());
    requests.acts.listen((_) => _onAct());
    requests.cards.revision.listen((_) => _onCard());
  }

  /// What someone looks for first in what they asked for. Between those that stand the same, the newest.
  static const _ownOrder = [
    Standing.there,
    Standing.loading,
    Standing.approved,
    Standing.waiting,
    Standing.declined,
    Standing.failed,
  ];

  /// What is only news for a while.
  static const _passing = {Standing.there, Standing.declined};

  final SeerrConnection _connection;
  final Requests _requests;
  final DateTime Function() _now;
  final Logger _logger;

  final shelves = Shelves();

  /// Those that whoever runs the service set up. Null until the first answer.
  List<Shelf>? _rows;
  DateTime? _askedAt;
  Future<void>? _loading;

  /// Only there while they have something in them.
  _RequestRow? _waiting;
  _RequestRow? _own;

  /// What they asked for, in the order of its row.
  List<RequestEntry> _ownEntries = const [];

  /// What the rows of requests were last taken from.
  final _lists = <RequestFilter, PagedList<RequestEntry>>{};

  /// Goes up with every question about their own requests, so that an older answer can be told.
  int _question = 0;

  /// Asks which rows there are. With rows from before it is done at once, and renews them behind when they are old.
  Future<void> load() async {
    // Someone who was signed out has to hear of it.
    if (_rows == null || _connection.state.value != SeerrState.on) {
      return _loadRows();
    }

    unawaited(_isOld ? _renew() : Future.wait([_requests.countWaiting(), reloadRequests()]));
  }

  bool get _isOld => _now().difference(_askedAt!) >= discoverLife;

  Future<void> _renew() async {
    try {
      await _loadRows();
      await shelves.renew();
    } on Exception catch (error) {
      _logger.debug('The rows from before have to do: $error');
    }
  }

  Future<void> _loadRows() => _loading ??= _askForRows().whenComplete(() => _loading = null);

  /// Everything at once, with what they could do before. That can have changed since.
  Future<void> _askForRows() async {
    final couldDecide = _connection.person?.canDecide;
    unawaited(_connection.prepare());
    if (_rows == null && _requests.waiting.value > 0) {
      _waiting = _newWaiting();
      unawaited(_waiting!.shelf.ensure());
    }
    final rows = _openRows();
    await Future.wait([rows, _connection.refreshPerson(), _requests.countWaiting(), _askForOwn()]);
    if (couldDecide != null && couldDecide != _connection.person?.canDecide) {
      await _requests.countWaiting();
    }
    if (SeerrState.connected.contains(_connection.state.value)) {
      _rows = await rows;
      _askedAt = _now();
      _arrange();
    }
  }

  Future<List<Shelf>> _openRows() async => [
    for (final row in await _connection.runWithoutPictures((service) => service.getRows())) _requests.newShelf(row),
  ];

  /// After something was asked for or decided. A row that has nothing left goes.
  Future<void> reloadRequests() => Future.wait([
    shelves.reload(const {ShelfKind.waitingRequests}),
    _askForOwn().then((_) {
      _arrange();
      return shelves.reload(const {ShelfKind.ownRequests});
    }),
  ]);

  /// Without an answer the row stays, or stays away.
  Future<void> _askForOwn() async {
    final question = ++_question;
    try {
      final own = await _getOwn();
      if (question == _question) {
        _ownEntries = own;
      }
    } on Exception catch (error) {
      _logger.debug('Nobody knows what they asked for: $error');
    }
  }

  Future<List<RequestEntry>> _getOwn() async {
    final entries = await _startList(RequestFilter.own, limit: pageSize);
    final since = _now().subtract(recentRequestAge);
    return [
      for (final standing in _ownOrder)
        for (final entry in entries)
          if (entry.standing == standing && (!_passing.contains(standing) || entry.request.changedAt.isAfter(since)))
            entry,
    ];
  }

  Future<List<RequestEntry>> _startList(RequestFilter filter, {required int limit}) async {
    final list = _requests.newRequestList(filter);
    final entries = await list.take(limit);
    _lists[filter] = list;
    return entries;
  }

  /// All requests of a kind. What a row has the start of is there at once, and asked for again.
  PagedList<RequestEntry> openList(RequestFilter filter) {
    final list = _lists[filter] ?? _requests.newRequestList(filter);
    _requests.renewList(list, filter);
    return list;
  }

  void _arrange() {
    final rows = _rows;
    if (rows == null) {
      return;
    }

    _waiting = _requests.waiting.value > 0 ? _waiting ?? _newWaiting() : null;
    _own = _ownEntries.any((entry) => !_requests.isSettled(entry.request)) ? _own ?? _newOwn() : null;
    shelves.show([?_waiting?.shelf, ?_own?.shelf, ...rows]);
  }

  /// It first asks everything that downloads for it, which can take long.
  _RequestRow _newWaiting() => _RequestRow(
    ShelfKind.waitingRequests,
    ask: () => _startList(RequestFilter.waiting, limit: shelfLimit),
    requests: _requests,
    logger: _logger,
  );

  _RequestRow _newOwn() =>
      _RequestRow(ShelfKind.ownRequests, ask: () async => _ownEntries, requests: _requests, logger: _logger);

  void _onState(SeerrState state) {
    if (SeerrState.connected.contains(state)) {
      return;
    }

    _question++;
    _loading = null;
    _rows = _waiting = _own = null;
    _ownEntries = const [];
    _lists.clear();
    shelves.show(const []);
  }

  /// Somebody asked for something, or decided, wherever that was.
  void _onCount() {
    _arrange();
    unawaited(shelves.reload(const {ShelfKind.waitingRequests}));
  }

  void _onAct() {
    _waiting?.dropSettled();
    _own?.dropSettled();
    if (_rows != null || _loading != null) {
      unawaited(reloadRequests());
    }
  }

  void _onCard() {
    _waiting?.fill();
    _own?.fill();
  }

  /// What stands behind a card of the row that waits.
  RequestEntry? waitingFor(BaseItemDto item) => _waiting?.entries[item.id];

  /// What stands behind a card of what they asked for.
  RequestEntry? ownFor(BaseItemDto item) => _own?.entries[item.id];
}

/// A row of titles that were asked for. One of which there are several requests is one card, about the first. It is
/// there as soon as the requests are, and the names follow.
class _RequestRow {
  _RequestRow(
    ShelfKind kind, {
    required Future<List<RequestEntry>> Function() ask,
    required Requests requests,
    required Logger logger,
  }) : _ask = ask,
       _requests = requests {
    shelf = Shelf(id: kind.name, kind: kind, isLazy: true, logger: logger, load: _load)
      // One can come just before the row does.
      ..items.listen((_) => fill());
  }

  final Future<List<RequestEntry>> Function() _ask;
  final Requests _requests;
  late final Shelf shelf;

  /// By the id of the card.
  Map<String?, RequestEntry> entries = const {};
  int _attempt = 0;

  /// They go at once, because the next answer can take long.
  void dropSettled() {
    final cards = shelf.items.value ?? const [];
    final left = [
      for (final card in cards)
        if (entries[card.id] case final entry? when !_requests.isSettled(entry.request)) card,
    ];
    if (left.length < cards.length) {
      shelf.items.value = left;
    }
  }

  /// Puts in the cards that have come since.
  void fill() {
    final cards = shelf.items.value ?? const [];
    final filled = [for (final card in cards) _requests.cards[card.outside!] ?? card];
    if (cards.indexed.any((at) => !identical(at.$2, filled[at.$1]))) {
      shelf.items.value = filled;
    }
  }

  Future<List<BaseItemDto>> _load() async {
    final attempt = ++_attempt;
    final titles = <OutsideRef, RequestEntry>{};
    for (final entry in await _ask()) {
      if (titles.length < shelfLimit && !_requests.isSettled(entry.request)) {
        titles.putIfAbsent(entry.request.title, () => entry);
      }
    }
    if (attempt == _attempt) {
      entries = {for (final MapEntry(:key, :value) in titles.entries) outsideId(key.kind, key.number): value};
      _requests.cards
        ..retry(titles.keys)
        ..want(shelf.kind, titles.keys);
    }
    return [for (final title in titles.keys) _requests.cards[title] ?? newNameless(title)];
  }
}
