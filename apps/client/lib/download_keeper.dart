import 'dart:async';

import 'package:core/core.dart';

import 'constants.dart';
import 'download_words.dart';
import 'i18n.dart';
import 'platform/platform.dart';
import 'scope.dart';

/// Keeps going what people take along, whoever is watching and also without a page: opens what is here, goes on when
/// something may be different by now, and tells the system how far it is.
class DownloadKeeper {
  DownloadKeeper(
    this._services, {
    required Downloads downloads,
    required TitleKeeping keeping,
    required Observable<Session?> session,
    required bool Function() isSeen,
  }) : _downloads = downloads,
       _keeping = keeping,
       _session = session,
       _isSeen = isSeen {
    _stops = [
      session.listen((_) => unawaited(_enter())),
      if (_services.platform.network case Network(:final way))
        way.listen((way) => way.kind == NetworkKind.none ? null : _try(_downloads.retry)),
      _downloads.revision.listen((_) => _tellSoon()),
      _downloads.progress.listen((_) => _tellSoon()),
      _keeping.placeChanges.listen((_) => _isOpen ? _try(_downloads.recount) : null).cancel,
      _services.preferences.downloadPlace.listen((_) => _isOpen ? _try(_downloads.retry) : null),
      _keeping.pauses.listen((_) => _try(_pauseAll)).cancel,
      _keeping.wakes.listen((_) => _isOpen ? _refresh() : null).cancel,
      // One that is just being told is not kept waiting.
      _downloads.hasUntold.listen((_) => _isOpen && _refreshing == null ? _tellWaiting() : null),
    ];
    unawaited(_enter());
  }

  final Services _services;
  final Downloads _downloads;
  final TitleKeeping _keeping;
  final Observable<Session?> _session;
  final bool Function() _isSeen;
  late final List<void Function()> _stops;
  var _ofSession = <void Function()>[];
  bool _isOpen = false;

  /// Whether this person has anything here, for the next start.
  Setting<bool>? _hasDownloads;

  /// Whether that was known soon enough to look for the server first.
  bool _hasLooked = false;
  Future<void>? _refreshing;
  Timer? _opening;
  Timer? _looks;
  Timer? _telling;

  /// What the system knows. It keeps that when the program ends, so at the start nobody can say.
  DownloadNews? _told;
  bool _hasTold = false;

  void close() {
    for (final stop in [..._stops, ..._ofSession]) {
      stop();
    }
    _opening?.cancel();
    _looks?.cancel();
    _telling?.cancel();
  }

  /// Someone sees the app again.
  void show() {
    unawaited(_isOpen ? _refresh() : _open());
    unawaited(_removeWatched());
    unawaited(_findServer());
    _look();
  }

  /// Someone who has something here hears within a second that the server is away. When it is there, nothing waits for it
  /// any longer.
  Future<void> _findServer() async {
    final session = _session.value;
    if (session case Session(client: final HereClient client, :final here?) when here.hasAny && _isSeen()) {
      if (await client.look()) {
        await _try(_downloads.retryAway);
      }
    }
  }

  /// Another person, or nobody.
  Future<void> _enter() async {
    for (final stop in _ofSession) {
      stop();
    }
    _ofSession = [];
    final session = _session.value;
    if (session case Session(client: final HereClient client, :final here?)) {
      final hasDownloads = _hasDownloads = Setting.flag(
        _services.platform.store,
        '${session.account.id}/has_downloads',
        initial: false,
      );
      _ofSession = [
        client.isAway.listen((isAway) {
          _follow(session);
          if (!isAway && _isOpen) {
            unawaited(_refresh());
            unawaited(_try(_downloads.retryAway));
          }
        }),
        _downloads.revision.listen((_) => _follow(session)),
        session.player.state.listen((_) => session.player.isIdle ? unawaited(_removeWatched()) : null),
        here.changes.listen(session.changes.add).cancel,
      ];
      if (_isOpen) {
        _follow(session);
        return _findServer();
      }

      // Whoever has something here sees it within a second without the server, and with it nothing comes before the page.
      final isAwaited = _isSeen() && (!hasDownloads.value || await client.look());
      _hasLooked = hasDownloads.value;
      if (isAwaited && !_isOpen) {
        _opening ??= Timer(downloadsDelay, () => unawaited(_open()));
        return;
      }
    }
    await _open();
  }

  Future<void> _open() async {
    _opening?.cancel();
    await _try(_downloads.open);
    _isOpen = true;
    _tellSoon();
    if (_session.value case final Session session) {
      _follow(session);
    }
    if (!_hasLooked) {
      unawaited(_findServer());
    }
    await _refresh();
  }

  /// Also tells servers what they have missed.
  Future<void> _refresh() => _refreshing ??= _try(_downloads.refresh).whenComplete(() {
    _refreshing = null;
    _tellWaiting();
  });

  /// The device may end the program as soon as it hears that all is told.
  void _tellWaiting() => unawaited(
    _try(() async {
      await _services.platform.store.flush();
      await _keeping.tellWaiting(isWaiting: _downloads.hasUntold.value);
    }),
  );

  Future<void> _try(Future<void> Function() work) async {
    try {
      await work();
    } on Exception catch (error, stack) {
      _services.logger.error('Downloads failed', error, stack);
    }
  }

  void _follow(Session session) {
    if (!_isOpen || session != _session.value) {
      return;
    }

    final has = session.here!.wishes.isNotEmpty;
    _hasDownloads!.value = has;
    final isAway = has && (session.client as HereClient).isAway.value;
    final wasAway = session.isWithoutServer.value;
    session.isWithoutServer.value = isAway;
    if (wasAway && !isAway) {
      // Meanwhile lists had no more than what is here.
      session.home.viewsRevision.value++;
      session.changes.add(const LibraryChange.anything());
    }
    _look();
  }

  /// Without the server somebody has to notice that it is back, also on pages that ask it nothing.
  void _look() {
    if (!(_session.value?.isWithoutServer.value ?? false)) {
      _looks?.cancel();
      _looks = null;
      return;
    }

    _looks ??= Timer.periodic(hereLookInterval, (_) {
      if (_isSeen()) {
        unawaited((_session.value!.client as HereClient).look());
      }
    });
  }

  /// Only once nothing plays: a player opens its file anew for each jump.
  Future<void> _removeWatched() async {
    final session = _session.value;
    if (session == null || !_isOpen || !_services.preferences.removesWatched.value || !session.player.isIdle) {
      return;
    }

    final watched = {for (final title in session.here!.watchedSince) title.id!};
    if (watched.isNotEmpty) {
      await _try(() => session.here!.removeTitles(watched));
    }
  }

  Iterable<({Account account, PersonDownloads person, DownloadWish wish, DownloadProgress progress})>
  _listMissing() sync* {
    for (final account in _services.accounts.all.value) {
      final person = _downloads.of(account);
      for (final wish in person.wishes.where((wish) => !wish.isPaused)) {
        final progress = person.sumUp(wish);
        if (progress.phase == FetchPhase.running || progress.phase == FetchPhase.waiting) {
          yield (account: account, person: person, wish: wish, progress: progress);
        }
      }
    }
  }

  Future<void> _pauseAll() async {
    for (final (:person, :wish, account: _, progress: _) in [..._listMissing()]) {
      await person.pause(wish, isPaused: true);
    }
  }

  void _tellSoon() {
    if (_isOpen) {
      _telling ??= Timer(downloadNewsInterval, () {
        _telling = null;
        final news = _findNews();
        if (news != _told || !_hasTold) {
          _told = news;
          _hasTold = true;
          unawaited(_try(() => _keeping.tell(news)));
        }
      });
    }
  }

  DownloadNews? _findNews() {
    final missing = [..._listMissing()];
    if (missing.isEmpty) {
      return null;
    }

    final (:account, :person, :wish, :progress) = missing.first;
    final received = missing.fold(0, (sum, one) => sum + one.progress.received);
    final total = missing.fold(0, (sum, one) => sum + one.progress.total);
    final isAlone = missing.length == 1;
    final isRunning = missing.any((one) => one.progress.phase == FetchPhase.running);
    return DownloadNews(
      // What someone has behind a PIN nobody else gets to see here either.
      title: isAlone && account.pin == null ? nameDownload(wish.item) : plural('downloads', missing.length),
      detail:
          (isRunning ? null : describeWaiting(wish, progress)) ??
          describeProgress(
            received: received,
            total: total,
            left: isAlone ? person.getTimeLeft(wish) : null,
            isGuess: missing.any((one) => one.wish.titles.any(isCopied)),
          ),
      kind: t('downloads'),
      pause: t('pause'),
      share: total == 0 ? null : received / total,
      isRunning: isRunning,
      mayCost: missing.any((one) => _downloads.mayCost(one.wish)),
    );
  }
}
