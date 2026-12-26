import 'dart:async';
import 'dart:math';

import '../constants.dart';
import '../ports.dart';
import 'plain_fetcher.dart';
import 'system_source.dart';

/// Fetches files as a [PlainFetcher] does, only that a system loads them for it. So they go on coming while the app sleeps
/// and after it was ended, and are put together once it runs. See [SystemSource] for what comes only while it does.
class SystemFetcher implements Fetcher {
  SystemFetcher({
    required DownloadFolder folder,
    required FileSource source,
    required SystemLoader loader,
    required Logger logger,
    required DateTime Function() now,
    bool Function()? isLineCostly,
    int portionBytes = systemLoadBytes,
  }) : _source = SystemSource(
         folder: folder,
         source: source,
         loader: loader,
         logger: logger,
         portionBytes: portionBytes,
       ) {
    _plain = PlainFetcher(
      folder: folder,
      source: _source,
      logger: logger,
      now: now,
      isLineCostly: isLineCostly,
      countAhead: _source.countAhead,
      isHere: _source.isHere,
    );
    _plain.reports.listen(_onReport);
    _source.changes.listen(_onMore);
  }

  final SystemSource _source;
  late final PlainFetcher _plain;
  final _reports = StreamController<FetchReport>.broadcast(sync: true);

  /// What was last said of each file, without what the system has ahead.
  final _latest = <String, FetchReport>{};

  @override
  Stream<FetchReport> get reports => _reports.stream;

  @override
  Future<List<FetchReport>> recall() async => [for (final report in await _plain.recall()) _count(report)];

  @override
  Future<void> want(List<FetchOrder> orders) async {
    _latest.removeWhere((name, _) => !orders.any((order) => order.name == name));
    await _source.announce(orders);
    await _plain.want(orders);
    await _source.settle();
  }

  @override
  Future<void> retry({Set<String>? names}) => _plain.retry(names: names);

  void _onReport(FetchReport report) {
    _latest[report.name] = report;
    _reports.add(_count(report));
  }

  void _onMore(String name) {
    switch (_latest[name]) {
      case final FetchReport report when report.phase == FetchPhase.running:
        _reports.add(_count(report));
      // It rested because nothing had come for a while.
      case FetchReport(problem: FetchProblem.serverAway, :final received) when _source.isComing(name, received):
        unawaited(_plain.retry(names: {name}));
      // It came by a line that cost nothing, and is only heard of now.
      case FetchReport(problem: FetchProblem.costlyNetwork, :final received) when _source.isHere(name, received):
        unawaited(_plain.retry(names: {name}));
      case _:
    }
  }

  /// With what the system has of a file, which a [PlainFetcher] does not know of.
  FetchReport _count(FetchReport report) {
    final FetchReport(:name, :phase, :received, :total, :problem, :made) = report;
    final all = received + (phase == FetchPhase.done ? 0 : _source.countAhead(name, from: received));
    return FetchReport(
      name: name,
      phase: phase,
      received: total == null ? all : min(all, max(received, total)),
      total: total,
      problem: problem,
      made: made,
    );
  }
}
