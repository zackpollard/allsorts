import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../language/language.dart';
import '../library/item_source.dart';
import '../library/paged_list.dart';
import '../library/shelf.dart';
import '../observable.dart';
import '../ports.dart';
import 'outside_item.dart';
import 'seerr_client.dart';
import 'seerr_connection.dart';
import 'standing.dart';
import 'title_cards.dart';

/// Whose requests a list is about.
enum RequestFilter { waiting, all, own }

const _kinds = {BaseItemKind.movie: OutsideKind.film, BaseItemKind.series: OutsideKind.series};

const _there = {Standing.there, Standing.partlyThere};
const _requested = {Standing.waiting, Standing.approved, Standing.loading};

/// What someone can ask for, and how it stands with it.
class Requests {
  Requests({
    required SeerrConnection connection,
    required JellyfinClient client,
    required this.language,
    required DateTime Function() now,
    required Logger logger,
  }) : _connection = connection,
       _client = client,
       _now = now,
       _logger = logger;

  final SeerrConnection _connection;
  final JellyfinClient _client;

  /// Of the texts about titles. Its country decides which age ratings they have.
  final LanguageTag Function() language;
  final DateTime Function() _now;
  final Logger _logger;

  /// Goes up whenever it stands differently with something.
  final revision = Observable(0);

  /// How many wait for an answer, for those who decide. Otherwise 0.
  final waiting = Observable(0);

  /// Goes up with everything someone here asked for, took back or decided, also when it was refused.
  final acts = Observable(0);

  /// What became of those that waited until someone here decided or took them back, which a list on its way may not know
  /// yet. Null where someone else was quicker.
  final _settled = <int, Standing?>{};

  final _reports = <String, Report>{};

  /// Goes up with every change someone makes here, so that an answer from before it can be told.
  int _turn = 0;
  final _changed = <String, int>{};

  /// Those on their way. Several parts of a page can want the same one, which is long.
  final _titles = <(OutsideRef, int), Future<OutsideTitle>>{};

  /// The collection each known film belongs to.
  final _collections = <OutsideRef, int?>{};

  /// Of titles that someone asked for, for lists that have only their numbers.
  late final cards = TitleCards(load: (title) async => (await _getTitle(title)).item, logger: _logger);

  /// As far as anything has said so.
  Report reportOf(BaseItemDto item) => _reports[item.id] ?? const Report();

  bool canAsk(BaseItemDto item, {bool is4k = false}) => switch (item.outside) {
    (:final kind, number: _) => _canAsk(kind, is4k: is4k),
    null => false,
  };

  bool _canAsk(OutsideKind kind, {required bool is4k}) {
    final facts = _connection.facts;
    final has4k = kind == OutsideKind.film ? facts?.hasFilms4k : facts?.hasSeries4k;
    return (!is4k || (has4k ?? false)) && (_connection.person?.canAsk(kind, is4k: is4k) ?? false);
  }

  /// The row below what the library has. Null for a library of neither films nor series, and when not connected.
  Shelf? newSearchShelf(String term, {required List<Shelf> above, BaseItemDto? library}) {
    final rows = [
      for (final shelf in above)
        if (shelf.all?.kinds.any(_kinds.containsKey) ?? false) shelf,
    ];
    final kinds = library == null
        ? _kinds.values
        : [for (final row in rows) ...row.all!.kinds.map((kind) => _kinds[kind]).nonNulls];
    final isShown = SeerrState.connected.contains(_connection.state.value);
    return isShown && kinds.isNotEmpty
        ? _newRow(
            id: ['outside', term, ?library?.id].join(' '),
            kind: ShelfKind.notInLibrary,
            open: () async => _openSearch(term, rows: rows, kinds: {...kinds}),
          )
        : null;
  }

  /// Nothing is called missing that our own server could not look up.
  Future<PagedList<BaseItemDto>> _openSearch(
    String term, {
    required List<Shelf> rows,
    required Set<OutsideKind> kinds,
  }) async {
    await Future.wait([for (final row in rows) row.ensure()]);
    if (rows.map((row) => row.failure.value).nonNulls.firstOrNull case final failure?) {
      throw failure;
    }

    final ours = {
      for (final row in rows)
        for (final item in row.items.value ?? const <BaseItemDto>[]) (kind: _kinds[item.type], number: item.tmdbNumber),
    };
    return _newList(
      SeerrList.search(term),
      isWanted: (card) =>
          _isMissing(card) && kinds.contains(card.item.outside!.kind) && !ours.contains(card.item.outside),
    );
  }

  static bool _isMissing(OutsideCard card) =>
      card.report.standing != Standing.blocked && !_there.contains(card.report.standing);

  /// Without repeats, and without what the owner wants left out.
  PagedList<BaseItemDto> newList(SeerrList list) => _newList(
    list,
    isWanted: (card) {
      final (standing, facts) = (card.report.standing, _connection.facts);
      return !(standing == Standing.blocked ||
          ((facts?.hidesThere ?? false) && _there.contains(standing)) ||
          ((facts?.hidesRequested ?? false) && _requested.contains(standing)));
    },
  );

  PagedList<BaseItemDto> _newList(SeerrList list, {required bool Function(OutsideCard card) isWanted}) => PagedList(
    pageSize: shelfLimit,
    load: _Gathering(
      isWanted: isWanted,
      load: (page) => _getCards(list, page: page),
    ).load,
  );

  Future<({List<OutsideCard> cards, int pages})> _getCards(SeerrList list, {required int page}) async {
    final asked = _turn;
    final answer = await _connection.run((service) => service.getCards(list, page: page, language: language()));
    _learn(answer.cards, asked: asked);
    return answer;
  }

  /// A row of titles loads when someone gets there. One of names to choose from, such as genres, loads at once and is
  /// left out when they cannot be had.
  Shelf newShelf(DiscoverRow row) {
    final (:id, :kind, :name, :list) = row;
    return list == null
        ? Shelf(
            id: 'outside $id',
            kind: kind,
            logger: _logger,
            load: () => _connection.run((service) => service.getSubjects(_subjects[kind]!, language: language())),
          )
        : _newRow(id: 'outside $id', kind: kind, name: name, open: () async => newList(list));
  }

  static const _subjects = {
    ShelfKind.filmGenres: OutsideKind.filmGenre,
    ShelfKind.seriesGenres: OutsideKind.seriesGenre,
    ShelfKind.studios: OutsideKind.studio,
    ShelfKind.networks: OutsideKind.network,
  };

  /// The start of a list. It opens anew whenever the row loads.
  Shelf _newRow({
    required String id,
    required ShelfKind kind,
    String? name,
    required Future<PagedList<BaseItemDto>> Function() open,
  }) {
    late PagedList<BaseItemDto> list;
    return Shelf(
      id: id,
      kind: kind,
      name: name,
      logger: _logger,
      isLazy: true,
      limit: shelfLimit,
      whole: () => list,
      load: () async => (list = await open()).take(shelfLimit),
    );
  }

  /// With our own item for it, which Seerr may not know. A card has the name already, so our server is asked beside it.
  Future<OutsideTitle> getTitle(BaseItemDto item) async {
    final asked = {if (item.name case final name?) name: _findByName(name, item)..ignore()};
    final title = await _getTitle(item.outside!);
    return title.foundAs(await findInLibrary(title.item, asked: asked));
  }

  Future<OutsideTitle> _getTitle(OutsideRef title) {
    final question = (title, _turn);
    // Unawaited, because it would wait for itself.
    return _titles[question] ??= _askForTitle(title).whenComplete(() => unawaited(_titles.remove(question)));
  }

  Future<OutsideTitle> _askForTitle(OutsideRef title) async {
    final asked = _turn;
    final answer = await _connection.run(
      (service) => service.getTitle(title, language: language(), hasSpecials: _connection.facts?.hasSpecials ?? false),
    );
    _learn([(item: answer.item, report: summarize(answer.normal, answer.in4k))], asked: asked, isWhole: true);
    _collections[title] = answer.collection;
    return answer;
  }

  /// Someone from a cast. One of ours when the library has them: their page then takes the place of this one.
  Future<BaseItemDto> getPerson(BaseItemDto person) async {
    final outside = _connection.run((service) => service.getPerson(person.outside!.number, language: language()))
      ..ignore();
    return await findInLibrary(person) ?? await outside;
  }

  /// Our own item for a title or person from outside, if this person can see it. Names that were [asked] for already are
  /// not asked for again.
  Future<BaseItemDto?> findInLibrary(BaseItemDto item, {Map<String, Future<BaseItemDto?>> asked = const {}}) async {
    // Our server may have it under the name from where it was made.
    for (final name in {?item.name, ?item.originalTitle}) {
      if (await (asked[name] ?? _findByName(name, item)) case final ours?) {
        return ours;
      }
    }

    // It can lack the number there. Our server leaves out what this person cannot see.
    final id = reportOf(item).serverId;
    return id == null ? null : (await ItemSource(_client).getInOrder([id])).firstOrNull;
  }

  Future<BaseItemDto?> _findByName(String name, BaseItemDto item) async {
    final found = await _client.library.getItems(
      searchTerm: name,
      recursive: true,
      includeItemTypes: [item.type!],
      fields: const [...cardFields, ItemFields.providerIds],
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
      limit: searchLimit,
      enableTotalRecordCount: false,
    );
    return found.items.where((ours) => ours.tmdbNumber == item.outside!.number).firstOrNull;
  }

  /// What is not in the library around a film, series, person or collection, also one from outside. Nothing is called
  /// missing that our own server could not look up.
  Future<List<BaseItemDto>> getMissingAround(BaseItemDto item) async {
    final number = await _findNumber(item);
    if (number == null) {
      return const [];
    }

    final asked = _turn;
    final cards = await _getAround(item, number);
    _learn(cards, asked: asked);
    final kind = _kinds[item.type];
    final seen = <String?>{if (kind != null) outsideId(kind, number)};
    return _getMissing([
      for (final card in cards)
        if (_isMissing(card) && seen.add(card.item.id)) card.item,
    ]);
  }

  /// The first of [titles] that our own server does not have either. Seerr does not know what is in a library it does not
  /// look at, or what came since it last looked.
  Future<List<BaseItemDto>> _getMissing(List<BaseItemDto> titles) async {
    final missing = <BaseItemDto>[];
    for (var start = 0; start < titles.length && missing.length < shelfLimit; start += titlesAtOnce) {
      final some = titles.skip(start).take(titlesAtOnce).toList();
      final ours = await Future.wait(some.map(findInLibrary));
      missing.addAll([
        for (final (index, title) in some.indexed)
          if (ours[index] == null) title,
      ]);
    }
    return missing.take(shelfLimit).toList();
  }

  Future<List<OutsideCard>> _getAround(BaseItemDto item, int number) async => switch (item.type) {
    BaseItemKind.movie => await _getAroundFilm((kind: OutsideKind.film, number: number)),
    BaseItemKind.series => await _getSimilar((kind: OutsideKind.series, number: number)),
    BaseItemKind.person => await _connection.run((service) => service.getCredits(number, language: language())),
    BaseItemKind.boxSet => await _getCollection(number),
    _ => const [],
  };

  Future<List<OutsideCard>> _getAroundFilm(OutsideRef film) async => [
    for (final cards in await Future.wait([_getCollectionOf(film), _getSimilar(film)])) ...cards,
  ];

  Future<List<OutsideCard>> _getCollectionOf(OutsideRef film) async {
    final collection = _collections.containsKey(film) ? _collections[film] : (await _getTitle(film)).collection;
    return collection == null ? const [] : await _getCollection(collection);
  }

  Future<List<OutsideCard>> _getCollection(int number) =>
      _connection.run((service) => service.getCollection(number, language: language()));

  Future<List<OutsideCard>> _getSimilar(OutsideRef title) async =>
      (await _getCards(SeerrList.similarTo(title), page: 1)).cards;

  /// Null when nobody is connected, or when our server does not know the number. Cards do not have it.
  Future<int?> _findNumber(BaseItemDto item) async => switch (item) {
    _ when _connection.state.value != SeerrState.on => null,
    BaseItemDto(:final outside?) => outside.number,
    BaseItemDto(providerIds: null, :final id?) => (await _client.library.getItem(itemId: id)).tmdbNumber,
    _ => item.tmdbNumber,
  };

  /// What more there is to ask for around a film or series of the library: the seasons it lacks, or the film in 4K. Null
  /// when there can be nothing, or when its number is not known.
  Future<OutsideTitle?> getOutside(BaseItemDto ours) async {
    final kind = _kinds[ours.type];
    final number = kind == null ? null : await _findNumber(ours);
    if (kind == null || number == null) {
      return null;
    }

    final title = (kind: kind, number: number);
    if (kind == OutsideKind.series) {
      final answer = _getTitle(title)..ignore();
      final ownSeasons = await _getOwnSeasons(ours.id!);
      return (await answer).foundAs(ours, ownSeasons: ownSeasons);
    }

    final has4k = await _connection.runWithoutPictures((_) async => _canAsk(kind, is4k: true));
    return has4k ? (await _getTitle(title)).foundAs(ours) : null;
  }

  /// Those with something in them. For whoever wants to see what is missing, our server lists the others as well.
  Future<List<int>> _getOwnSeasons(String seriesId) async => [
    for (final season in (await _client.show.getSeasons(seriesId: seriesId, isMissing: false)).items)
      ?season.indexNumber,
  ];

  /// Without an answer as many as they like, because the service itself refuses what is too much.
  Future<Allowance> getAllowance(OutsideKind kind) async {
    final Allowance allowance;
    try {
      final (:films, :seasons) = await _connection.runWithoutPictures(
        (service) => service.getAllowances(_connection.person!.id),
      );
      allowance = kind == OutsideKind.film ? films : seasons;
    } on Exception catch (error) {
      _logger.debug('Nobody knows how many requests are left: $error');
      return const Allowance();
    }

    try {
      return allowance.left == 0 ? await _findNext(allowance, kind: kind) : allowance;
    } on Exception catch (error) {
      _logger.debug('Nobody knows when the next request is possible: $error');
      return allowance;
    }
  }

  /// The day enough of what was asked for no longer counts.
  Future<Allowance> _findNext(Allowance allowance, {required OutsideKind kind}) async {
    final Allowance(:limit, :used, :days) = allowance;
    if (days == null) {
      return allowance;
    }

    final (:entries, total: _) = await _connection.runWithoutPictures(
      (service) => service.getRequests(personId: _connection.person!.id, start: 0, limit: pageSize),
    );
    final period = Duration(days: days);
    final since = _now().subtract(period);
    final counted = [
      for (final (:request, report: _) in entries.reversed)
        if (request.title.kind == kind && request.status != RequestStatus.declined && request.askedAt.isAfter(since))
          request,
    ];
    var surplus = used - limit!;
    for (final request in counted) {
      surplus -= kind == OutsideKind.film ? 1 : request.seasons.length;
      if (surplus < 0) {
        return Allowance(limit: limit, used: used, days: days, nextOn: request.askedAt.add(period));
      }
    }
    return allowance;
  }

  /// Completes when it is asked for, also by a press before this one of which the answer got lost.
  Future<void> ask(OutsideTitle title, {required bool is4k, List<int> seasons = const []}) async {
    try {
      await _change(title.item.outside!, (service) => _send(service, title, is4k: is4k, seasons: seasons));
    } on Exception catch (error) {
      final refusal = switch (error) {
        SeerrRefused(reason: Refusal.taken) => Refusal.taken,
        SeerrUnreachable() => Refusal.silent,
        _ => null,
      };
      if (refusal == null) {
        rethrow;
      }

      if (!await _isAskedFor(title, is4k: is4k, seasons: seasons)) {
        throw SeerrRefused(refusal);
      }
    }
  }

  /// More seasons go into their request that still waits, so that whoever decides sees one.
  Future<void> _send(SeerrClient service, OutsideTitle title, {required bool is4k, required List<int> seasons}) async {
    final ref = title.item.outside!;
    final waiting = ref.kind == OutsideKind.series ? ownWaiting(title.report(is4k: is4k)) : null;
    if (waiting != null) {
      try {
        return await service.changeSeasons(waiting, {...waiting.seasons, ...seasons}.toList()..sort());
      } on SeerrRefused catch (error) {
        if (error.reason != Refusal.decided && error.reason != Refusal.gone) {
          rethrow;
        }
      }
    }
    await service.ask(ref, is4k: is4k, seasons: seasons);
  }

  /// Whether they have a request for it that [before] did not have.
  Future<bool> _isAskedFor(OutsideTitle before, {required bool is4k, required List<int> seasons}) async {
    try {
      final now = await _getTitle(before.item.outside!);
      final known = {for (final request in before.report(is4k: is4k).requests) request.id};
      return now
          .report(is4k: is4k)
          .requests
          .where((request) => _isOwn(request) && request.status != RequestStatus.declined)
          .any((request) => seasons.isEmpty ? !known.contains(request.id) : seasons.every(request.seasons.contains));
    } on Exception catch (error) {
      _logger.debug('Nobody knows whether it was asked for: $error');
      return false;
    }
  }

  bool _isOwn(TitleRequest request) => request.askerId == _connection.person?.id;

  /// The one of [report] this person can still take back.
  TitleRequest? ownWaiting(Report report) =>
      report.requests.where((request) => request.status == RequestStatus.waiting && _isOwn(request)).firstOrNull;

  /// Whether nobody has to decide on a request any more that a list still has as waiting.
  bool isSettled(TitleRequest request) => request.status == RequestStatus.waiting && _settled.containsKey(request.id);

  /// How it stands with what was asked for. Null as long as nobody knows what someone else decided.
  Standing? standingOf(RequestEntry entry) => isSettled(entry.request) ? _settled[entry.request.id] : entry.standing;

  Future<void> withdraw(TitleRequest request) =>
      _settle(request, (service) => service.withdraw(request.id), becomes: Standing.free);

  Future<void> decide(RequestEntry entry, {required bool isApproved}) {
    final (:request, :report) = entry;
    // Declining one for a film that is there after all, or blocked, would have it forget that.
    final isDone = const {Standing.there, Standing.blocked}.contains(report.standing);
    return _settle(
      request,
      (service) => !isApproved && isDone && request.title.kind == OutsideKind.film
          ? service.withdraw(request.id)
          : service.decide(request.id, isApproved: isApproved),
      becomes: isApproved ? Standing.approved : Standing.declined,
    );
  }

  Future<void> retry(TitleRequest request) => _change(request.title, (service) => service.retry(request.id));

  Future<void> _settle(
    TitleRequest request,
    Future<void> Function(SeerrClient service) change, {
    required Standing becomes,
  }) => _change(request.title, (service) async {
    try {
      await change(service);
    } on SeerrRefused catch (error) {
      // Someone else was quicker.
      if (const {Refusal.decided, Refusal.tooLate, Refusal.gone}.contains(error.reason)) {
        _settled[request.id] = error.reason == Refusal.gone ? Standing.free : null;
      }
      rethrow;
    }
    _settled[request.id] = becomes;
  });

  /// Whatever was asked before this is out of date by then, also when it was refused.
  Future<void> _change(OutsideRef title, Future<void> Function(SeerrClient service) change) async {
    try {
      await _connection.runWithoutPictures(change);
    } finally {
      _changed[outsideId(title.kind, title.number)] = ++_turn;
      acts.value++;
      unawaited(_getTitle(title).then<void>((_) {}, onError: (Object error) => _logger.debug('Not renewed: $error')));
      unawaited(countWaiting());
    }
  }

  /// Newest first. One's own come quickly, so that more of them are asked for at once.
  PagedList<RequestEntry> newRequestList(RequestFilter filter) => PagedList(
    pageSize: filter == RequestFilter.own ? pageSize : shelfLimit,
    load: (start, limit) async {
      final asked = _turn;
      final (:entries, :total) = await _connection.runWithoutPictures(
        (service) => service.getRequests(
          personId: filter == RequestFilter.own ? _connection.person!.id : null,
          isWaitingOnly: filter == RequestFilter.waiting,
          start: start,
          limit: limit,
        ),
      );
      _learn(_summarizeTitles(entries), asked: asked);
      return (items: entries, total: total);
    },
  );

  /// Asks again for what is in [list]. What someone here did shows at once, because the answer can take long.
  void renewList(PagedList<RequestEntry> list, RequestFilter filter) => list
    ..drop((entry) => filter == RequestFilter.waiting ? isSettled(entry.request) : standingOf(entry) == Standing.free)
    ..refresh();

  /// Several requests can be about one title, of which the furthest counts. Those in 4K say nothing about the ordinary
  /// version, which is what cards are about.
  static Iterable<OutsideCard> _summarizeTitles(List<RequestEntry> entries) {
    final reports = <String, Report>{};
    for (final (:request, :report) in entries.where((entry) => !entry.request.is4k)) {
      final id = outsideId(request.title.kind, request.title.number);
      final known = reports[id];
      if (known == null || report.standing.index > known.standing.index) {
        reports[id] = report;
      }
    }
    return [for (final MapEntry(:key, :value) in reports.entries) (item: BaseItemDto.of(id: key), report: value)];
  }

  Future<void> countWaiting() async {
    if (_connection.state.value != SeerrState.on) {
      waiting.value = 0;
      return;
    }

    try {
      waiting.value = await _connection.runWithoutPictures(
        (service) async => _connection.person!.canDecide ? await service.countWaiting() : 0,
      );
    } on Exception catch (error) {
      _logger.debug('Nobody knows how many requests wait: $error');
    }
  }

  /// Takes over how it stands with [cards], unless someone changed that here since it was [asked]. Only the page of a
  /// title says everything, so what is known from there is not lost to a list that says the same.
  void _learn(Iterable<OutsideCard> cards, {required int asked, bool isWhole = false}) {
    var hasChanged = false;
    for (final (:item, :report) in cards) {
      final id = item.id!;
      final known = _reports[id];
      if ((_changed[id] ?? 0) > asked || known == null && report.standing == Standing.free) {
        continue;
      }

      final isSame = known?.standing == report.standing;
      if (!isSame || isWhole) {
        _reports[id] = report;
      }
      hasChanged |= !isSame;
    }
    if (hasChanged) {
      revision.value++;
    }
  }
}

/// Fills pages from those of the service, of which some leave little once everything is left out that should be. A page
/// with a gap would show an empty card.
class _Gathering {
  _Gathering({required this.isWanted, required Future<({List<OutsideCard> cards, int pages})> Function(int page) load})
    : _load = load;

  final bool Function(OutsideCard card) isWanted;
  final Future<({List<OutsideCard> cards, int pages})> Function(int page) _load;
  final _found = <BaseItemDto>[];
  final _seen = <String?>{};
  int _next = 1;
  bool _isOver = false;
  Future<void> _last = Future.value();

  /// One after another, because each goes on where the one before stopped.
  Future<({List<BaseItemDto> items, int total})> load(int start, int limit) {
    final answer = _last.then((_) => _fill(start, limit));
    _last = answer.then((_) {}, onError: (_) {});
    return answer;
  }

  Future<({List<BaseItemDto> items, int total})> _fill(int start, int limit) async {
    final end = start + limit;
    for (var asked = 0; _found.length < end && !_isOver && asked < gatherLimit; asked++) {
      final (:cards, :pages) = await _load(_next);
      _isOver = _next++ >= pages;
      _found.addAll([
        for (final card in cards)
          if (isWanted(card) && _seen.add(card.item.id)) card.item,
      ]);
    }
    _isOver = _isOver || _found.length < end;
    return (items: [..._found.skip(start).take(limit)], total: _found.length + (_isOver ? 0 : limit));
  }
}
