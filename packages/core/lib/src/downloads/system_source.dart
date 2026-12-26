import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';
import 'plain_fetcher.dart';

/// Hands out files as a system loads them: in portions, some of them ahead, so that the app may sleep meanwhile. What the
/// server makes piece by piece comes from another source, because it only makes that for somebody who keeps asking.
class SystemSource implements FileSource {
  /// [portionBytes] is how much of a file the system loads at once.
  SystemSource({
    required DownloadFolder folder,
    required FileSource source,
    required SystemLoader loader,
    required Logger logger,
    required int portionBytes,
  }) : _portionBytes = portionBytes,
       _folder = folder,
       _source = source,
       _loader = loader,
       _logger = logger;

  final int _portionBytes;
  final DownloadFolder _folder;
  final FileSource _source;
  final SystemLoader _loader;
  final Logger _logger;
  final _changes = StreamController<String>.broadcast(sync: true);

  /// All that the system is good for, in the order they are to be fetched in.
  var _orders = <FetchOrder>[];
  final _loads = <String, _Load>{};

  /// How far each file has been handed out. A little of that may not have been written down yet.
  final _handedOut = <String, int>{};

  /// Those whose server sends all of a file whatever it is asked for.
  final _undivided = <String>{};
  bool _isRecalled = false;

  /// The names of files of which more has come.
  Stream<String> get changes => _changes.stream;

  /// Whether the system has what comes at [place] of a file, or will load it when its turn comes.
  bool isComing(String name, int place) =>
      _loadsAt(name, place).any((load) => load.report.isUnderWay || load.report.isWhole);

  /// Whether what comes at [place] of a file is on the device already.
  bool isHere(String name, int place) => _loadsAt(name, place).any((load) => load.report.isWhole);

  Iterable<_Load> _loadsAt(String name, int place) =>
      _loadsOf(name).where((load) => load.portion.start == _findPortion(load.portion.order, place).start);

  Iterable<_Load> _loadsOf(String name) => _loads.values.where((load) => load.portion.order.name == name);

  /// How many bytes of a file are here after [from], those included that were handed out and not written down yet.
  int countAhead(String name, {required int from}) {
    final place = max(from, _handedOut[name] ?? 0);
    var count = place - from;
    for (final _Load(:portion, :report) in _loadsOf(name)) {
      count += max(0, portion.start + report.received - max(portion.start, place));
    }
    return count;
  }

  /// Says what is wanted from now on. Whatever the system has done meanwhile counts, see [settle] for the rest.
  Future<void> announce(List<FetchOrder> orders) async {
    _orders = [...orders.where((order) => !order.isInPieces)];
    if (_isRecalled) {
      return;
    }

    final known = await _loader.recall();
    _loader.reports.listen(_onReport);
    _isRecalled = true;
    final portions = _listPortions();
    for (final report in known) {
      if (portions[report.id] case final _Portion portion when report.isUnderWay || report.isWhole) {
        _loads[report.id] = _Load(portion, facts: report.facts)..note(report);
      } else {
        _drop(report.id);
      }
    }
  }

  /// Stops what nobody wants any more, and has the system go on with what comes next.
  Future<void> settle() async {
    final portions = _listPortions();
    _handedOut.removeWhere((name, _) => !_orders.any((order) => order.name == name));
    for (final MapEntry(key: id, value: load) in [..._loads.entries]) {
      final portion = portions[id];
      if (portion == null || (!load.report.isWhole && (portion.order.isPaused || !load.isFor(portion)))) {
        _drop(id);
      }
    }
    await _loadAhead();
  }

  Map<String, _Portion> _listPortions() => {
    for (final order in _orders)
      for (final portion in _portionsOf(order)) portion.id: portion,
  };

  Iterable<_Portion> _portionsOf(FetchOrder order, {int from = 0}) sync* {
    for (var place = from; place < (order.size ?? _lengthOfUnknown);) {
      final portion = _findPortion(order, place);
      yield portion;
      place = portion.end ?? _lengthOfUnknown;
    }
  }

  /// The one with what is at [place]. Where they begin and end never changes for a file of the same length.
  _Portion _findPortion(FetchOrder order, int place) => switch (order.size) {
    null => _Portion(order, start: 0),
    final int size => _Portion(
      order,
      start: place - place % _portionBytes,
      end: min(place - place % _portionBytes + _portionBytes, size),
    ),
  };

  @override
  Future<void> tell(String method, Uri uri, {required String authorization}) =>
      _source.tell(method, uri, authorization: authorization);

  @override
  Future<FileAnswer> open(Uri uri, {required String authorization, required int start}) async {
    final order = _orders.where((order) => order.uri == uri && !_undivided.contains(order.name)).firstOrNull;
    if (order == null) {
      return _source.open(uri, authorization: authorization, start: start);
    }

    _handedOut[order.name] = start;
    // Whoever broke off at the very end of a portion has written it down already.
    final over = _loadsOf(order.name).where((load) => (load.portion.end ?? double.infinity) <= start);
    over.toList().forEach((load) => _drop(load.portion.id));
    final portion = _findPortion(order, start);
    final known = _loads[portion.id];
    final load = _find(portion);
    // Some subtitles have to be taken out of a long film first.
    final limit = order.size == null ? fetchAnswerLimit : fetchSilenceLimit;
    while (load.report.statusCode == null && load.report.isUnderWay) {
      // A system may begin with another portion. Then the server has said yes already.
      if (load == known && _loadsOf(order.name).any((load) => load.report.received > 0)) {
        _loadAgain(order.name);
        return FileAnswer(statusCode: 206, start: start, bytes: _handOut(portion, load, start));
      }

      await load.next.timeout(limit, onTimeout: () => throw const ServerUnreachable('The system has nothing yet'));
    }
    final LoadReport(:statusCode, :total) = load.report;
    if (statusCode == null) {
      throw const ServerUnreachable('The system has given up');
    }

    if (statusCode == 200 && portion.part != null) {
      _undivided.add(order.name);
      _loadsOf(order.name).toList().forEach((load) => _drop(load.portion.id));
      return _source.open(uri, authorization: authorization, start: start);
    }

    final isOther = order.size != null && total != null && total != order.size;
    if (isOther || (statusCode != 200 && statusCode != 206)) {
      _giveUp(load);
      return FileAnswer(statusCode: statusCode, start: start, total: total);
    }

    _loadAgain(order.name);
    return FileAnswer(statusCode: statusCode, start: start, total: total, bytes: _handOut(portion, load, start));
  }

  /// Everything from [start] on, one portion after the other. An empty block says that more is coming.
  Stream<List<int>> _handOut(_Portion first, _Load firstLoad, int start) async* {
    var (portion, load, at) = (first, firstLoad, start);
    while (true) {
      while (load.report.isUnderWay) {
        await load.next;
        yield const [];
      }
      final LoadReport(:isWhole, :received, :statusCode, :total) = load.report;
      final isOther = received != (portion.length ?? received) || (total ?? portion.order.size) != portion.order.size;
      if (!isWhole || (portion.length != null && isOther)) {
        _giveUp(load);
        throw ServerUnreachable('A portion ended with $statusCode after $received of $total');
      }

      try {
        await for (final block in _loader.read(portion.id, start: at - portion.start)) {
          yield block;
        }
      } on ServerUnreachable {
        _giveUp(load);
        rethrow;
      }
      if (_loads[portion.id] == load) {
        _drop(portion.id);
      }
      at = portion.end ?? _lengthOfUnknown;
      _handedOut[portion.order.name] = at;
      _loadAgain(portion.order.name);
      if (at == (portion.order.size ?? _lengthOfUnknown)) {
        return;
      }

      portion = _findPortion(portion.order, at);
      load = _find(portion);
    }
  }

  /// What the system has of a portion or is loading of it. Begins anew when that is not good for anything.
  _Load _find(_Portion portion) {
    final known = _loads[portion.id];
    if (known != null && (known.report.isWhole || (known.report.isUnderWay && known.isFor(portion)))) {
      return known;
    }

    if (known != null) {
      _drop(portion.id);
    }
    return _begin(portion);
  }

  _Load _begin(_Portion portion) {
    final load = _loads[portion.id] = _Load(portion, facts: portion.load.facts);
    unawaited(
      _loader.begin(portion.load).onError<Exception>((error, stack) {
        _logger.error('The system does not load a file', error, stack);
        load.note(LoadReport(id: portion.id, phase: LoadPhase.lost));
      }),
    );
    return load;
  }

  /// Nothing came of it. It stays known, so that it is tried again only once somebody asks for it, or in [_loadAgain].
  void _giveUp(_Load load) {
    load.note(LoadReport(id: load.portion.id, phase: LoadPhase.lost));
    _throwAway(load.portion.id);
  }

  void _drop(String id) {
    _loads.remove(id)?.note(LoadReport(id: id, phase: LoadPhase.lost));
    _throwAway(id);
  }

  /// The server hands out a file. So the system goes on with what it did not get of that before.
  void _loadAgain(String name) {
    final failed = _loadsOf(name).where((load) => !load.report.isUnderWay && !load.report.isWhole);
    failed.toList().forEach((load) => _drop(load.portion.id));
    unawaited(_loadAhead());
  }

  void _throwAway(String id) => unawaited(
    _loader.drop(id).onError<Exception>((error, _) => _logger.debug('A portion of a file stays behind: $error')),
  );

  void _onReport(LoadReport report) {
    final load = _loads[report.id];
    if (load == null || load.report.phase == LoadPhase.lost) {
      return;
    }

    load.note(report);
    if (report.received > 0) {
      final name = load.portion.order.name;
      // Whoever waits for another portion of the file hears that the server is there.
      _loadsOf(name).where((other) => other != load).forEach((other) => other.note(other.report));
      _changes.add(name);
    }
    if (!report.isUnderWay) {
      unawaited(_loadAhead());
    }
  }

  /// Gives the system as much as there is room for, with some to spare to put portions together in.
  Future<void> _loadAhead() async {
    try {
      final present = await _folder.list();
      final room = await _folder.getRoom() - roomToKeep - FetchLane.values.length * _portionBytes;
      final useful = _loads.values.where((load) => load.report.isUnderWay || load.report.isWhole);
      final missing = useful.fold(
        0,
        (sum, load) => sum + (load.portion.length ?? load.report.received) - load.report.received,
      );
      var (left, count) = (room - missing, useful.length);
      final orders = _orders.where((order) => !order.isPaused && !_undivided.contains(order.name));
      for (final order in orders) {
        final from = _handedOut[order.name] ?? present[PlainFetcher.partOf(order)] ?? 0;
        for (final portion in _portionsOf(order, from: from)) {
          if (_loads.containsKey(portion.id)) {
            continue;
          }

          left -= portion.length ?? 0;
          if (left < 0 || ++count > systemLoadLimit) {
            return;
          }

          _begin(portion);
        }
      }
    } on Exception catch (error, stack) {
      _logger.error('Nothing is loaded ahead', error, stack);
    }
  }
}

/// There is one portion of a file whose length nobody knows.
const _lengthOfUnknown = 1;

/// A part of a file that the system loads at once, or all of one whose length nobody knows.
class _Portion {
  _Portion(this.order, {required this.start, this.end});

  final FetchOrder order;
  final int start;
  final int? end;

  int? get length => end == null ? null : end! - start;

  String get id => '${order.name}.${order.size ?? 'all'}.$start';

  /// Null for all of the file.
  ({int start, int end})? get part => length == order.size ? null : (start: start, end: end!);

  SystemLoad get load => SystemLoad(
    id: id,
    uri: order.uri,
    authorization: order.authorization,
    lane: order.lane,
    mayCost: order.mayCost,
    part: part,
  );
}

class _Load {
  _Load(this.portion, {required this.facts}) : report = LoadReport(id: portion.id);

  final _Portion portion;
  final String? facts;
  LoadReport report;
  var _next = Completer<void>();

  /// Completes when there is something new.
  Future<void> get next => _next.future;

  bool isFor(_Portion portion) => facts == portion.load.facts;

  void note(LoadReport report) {
    this.report = report;
    _next.complete();
    _next = Completer();
  }
}
