import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';

/// How long to wait after a file could not be had [tries] times in a row.
Duration fetchPause(int tries) {
  final doublings = min(tries - 1, 16);
  final pause = fetchFirstPause * (1 << doublings);
  return pause < fetchLongestPause ? pause : fetchLongestPause;
}

/// Fetches files for as long as the app runs, for devices that have nothing of their own to do it with.
///
/// What there is of a file that is not whole has a name of its own with the size in it. So it goes on from there after
/// a restart, unless the server has another file by then. One whose size nobody knows begins again.
class PlainFetcher implements Fetcher {
  /// [isLineCostly] is for devices that also have a mobile network.
  PlainFetcher({
    required DownloadFolder folder,
    required FileSource source,
    required Logger logger,
    required DateTime Function() now,
    bool Function()? isLineCostly,
  }) : _folder = folder,
       _source = source,
       _logger = logger,
       _now = now,
       _isLineCostly = isLineCostly ?? (() => false);

  final DownloadFolder _folder;
  final FileSource _source;
  final Logger _logger;
  final DateTime Function() _now;
  final bool Function() _isLineCostly;
  final _reports = StreamController<FetchReport>.broadcast(sync: true);

  /// In the order they are to be fetched in.
  var _files = <String, _File>{};

  /// Those under way, also when nobody wants them any more, until nothing more is written.
  final _busy = <String, _File>{};
  int _wants = 0;

  @override
  Stream<FetchReport> get reports => _reports.stream;

  @override
  Future<List<FetchReport>> recall() async => [for (final file in _files.values) file.report];

  @override
  Future<void> want(List<FetchOrder> orders) async {
    final want = ++_wants;
    final present = await _folder.list();
    if (want != _wants) {
      return;
    }

    final known = _files;
    _files = {
      for (final order in orders)
        order.name: switch (known[order.name]) {
          final _File file when file.order == order => file,
          _ => _File(order, received: order.size == null ? 0 : present[partOf(order)] ?? 0),
        },
    };
    known.values.where((file) => _files[file.order.name] != file).forEach((file) => file.stop());
    await _clearUp(present.keys);
    _startNext();
  }

  @override
  Future<void> retry({Set<String>? names}) async {
    for (final file in _files.values.where((file) => file.report.problem != null)) {
      if (names?.contains(file.order.name) ?? true) {
        file.beginAnew();
      }
    }
    _startNext();
  }

  /// Throws away what was begun of files that nobody wants, or that have become others.
  Future<void> _clearUp(Iterable<String> present) async {
    final parts = {for (final file in _files.values.followedBy(_busy.values)) partOf(file.order)};
    for (final name in present.where((name) => name.endsWith(unfinishedEnding) && !parts.contains(name))) {
      await _folder.delete(name);
    }
  }

  static String partOf(FetchOrder order) =>
      [order.name, if (order.size case final int size) '.$size', unfinishedEnding].join();

  void _startNext() {
    for (final lane in FetchLane.values) {
      final underWay = _busy.values.where((file) => file.order.lane == lane).length;
      _files.values
          // The name may still be in use for an order that was replaced.
          .where((file) => file.order.lane == lane && file.isReady && !_busy.containsKey(file.order.name))
          .take(max(0, lane.atOnce - underWay))
          .toList()
          .forEach((file) => unawaited(_fetch(file)));
    }
  }

  Future<void> _fetch(_File file) async {
    final name = file.order.name;
    _busy[name] = file;
    _tell(file, FetchPhase.running);
    try {
      if (await _receive(file)) {
        _tell(file, FetchPhase.done);
      }
    } on _Trouble catch (trouble) {
      _rest(file, trouble.problem);
    } on NoRoomLeft {
      _rest(file, FetchProblem.noRoom);
    } on ServerUnreachable catch (error) {
      _logger.debug('A file stopped at ${file.received}: $error');
      _rest(file, FetchProblem.serverAway);
    } on Exception catch (error, stack) {
      _logger.error('Could not fetch a file', error, stack);
      _rest(file, FetchProblem.serverAway);
    }
    _busy.remove(name);
    final isOver = switch (_files[name]) {
      null => true,
      final other => partOf(other.order) != partOf(file.order),
    };
    if (isOver) {
      await _folder.delete(partOf(file.order)).onError<Exception>((error, _) => _logger.debug('Left behind: $error'));
    }
    _startNext();
  }

  /// Returns whether all of it is there. If not, somebody has stopped it.
  Future<bool> _receive(_File file) async {
    final FetchOrder(:name, :uri, :authorization, :size) = file.order;
    final part = partOf(file.order);
    if (await _folder.getSize(name) != null) {
      return true;
    }

    file.received = await _folder.getSize(part) ?? 0;
    if (size == null || file.received > size) {
      await _begin(file);
    }
    if (size == null || file.received < size) {
      _checkLine(file);
      await _checkRoom((size ?? 0) - file.received);
      final answer = await _source
          .open(uri, authorization: authorization, start: file.received)
          .timeout(fetchAnswerLimit, onTimeout: () => throw const ServerUnreachable('No answer'));
      try {
        await _check(file, answer);
      } on Exception {
        unawaited(answer.bytes.listen(null).cancel());
        rethrow;
      }
      await _write(file, answer.bytes);
    }
    if (file.isStopped) {
      return false;
    }

    if (file.received == 0) {
      await _folder.write(part, Uint8List(0));
    }
    await _folder.rename(part, name);
    return true;
  }

  Future<void> _begin(_File file) async {
    await _folder.delete(partOf(file.order));
    file.received = 0;
  }

  /// Whether what comes now is the rest of the file, or all of it.
  Future<void> _check(_File file, FileAnswer answer) async {
    final FileAnswer(:statusCode, :start, :total) = answer;
    switch (statusCode) {
      case 200 || 206:
        break;
      case 401 || 403:
        throw const _Trouble(FetchProblem.notAllowed);
      // Jellyfin says 400 for what it has never heard of.
      case 400 || 404 || 410:
        throw const _Trouble(FetchProblem.gone);
      // It is shorter by now than what there is of it.
      case 416:
        throw const _Trouble(FetchProblem.changed);
      case _:
        throw ServerUnreachable('Status $statusCode');
    }
    final size = file.order.size;
    if (size != null && total != null && total != size) {
      throw const _Trouble(FetchProblem.changed);
    }

    // Not every server sends parts. Some send all of it whatever they were asked for.
    if (start != file.received) {
      await _begin(file);
    }
    if (start != file.received) {
      throw const ServerUnreachable('Sent another part');
    }

    file.total = total ?? size;
  }

  Future<void> _write(_File file, Stream<List<int>> answer) async {
    final bytes = StreamIterator(answer);
    file.onStop = bytes.cancel;
    final block = BytesBuilder(copy: false);
    try {
      while (!file.isStopped &&
          await bytes.moveNext().timeout(
            fetchSilenceLimit,
            onTimeout: () => throw const ServerUnreachable('Nothing more came'),
          )) {
        block.add(bytes.current);
        if (file.received + block.length > (file.total ?? double.infinity)) {
          block.clear();
          throw const _Trouble(FetchProblem.changed);
        }

        if (block.length >= fetchBlockBytes) {
          await _writeDown(file, block);
          // An answer can outlive the network it began on.
          _checkLine(file);
          await _checkRoom((file.total ?? 0) - file.received);
          _tellNow(file);
        }
      }
    } finally {
      unawaited(bytes.cancel());
      await _writeDown(file, block);
    }
    if (!file.isStopped && file.received != (file.total ?? file.received)) {
      throw ServerUnreachable('Ended at ${file.received} of ${file.total}');
    }
  }

  Future<void> _writeDown(_File file, BytesBuilder block) async {
    if (block.isEmpty) {
      return;
    }

    final bytes = block.takeBytes();
    await _folder.append(partOf(file.order), bytes);
    // Something came, so this is a line that breaks off now and then, and not one that leads nowhere.
    file
      ..received += bytes.length
      ..tries = 0;
  }

  void _checkLine(_File file) {
    if (_isLineCostly() && !file.order.mayCost) {
      throw const _Trouble(FetchProblem.costlyNetwork);
    }
  }

  Future<void> _checkRoom(int needed) async {
    if (await _folder.getRoom() - needed < roomToKeep) {
      throw const _Trouble(FetchProblem.noRoom);
    }
  }

  void _rest(_File file, FetchProblem problem) {
    if (file.isStopped) {
      return;
    }

    if (problem.mayPass) {
      file.rest = Timer(fetchPause(++file.tries), () {
        file.beginAnew(tries: file.tries);
        _startNext();
      });
    }
    _tell(file, problem.mayPass ? FetchPhase.waiting : FetchPhase.failed, problem: problem);
  }

  void _tellNow(_File file) {
    final now = _now();
    if (now.difference(file.toldAt ?? DateTime(0)).abs() >= fetchReportInterval) {
      file.toldAt = now;
      _tell(file, FetchPhase.running);
    }
  }

  void _tell(_File file, FetchPhase phase, {FetchProblem? problem}) {
    if (!file.isStopped) {
      _reports.add(file.note(phase, problem));
    }
  }
}

class _File {
  _File(this.order, {required this.received}) : total = order.size;

  final FetchOrder order;
  int received;
  int? total;

  /// How often in a row nothing came of it.
  int tries = 0;
  late FetchReport report = note(FetchPhase.waiting);
  DateTime? toldAt;

  /// Runs while it waits to be tried again.
  Timer? rest;
  void Function()? onStop;
  bool isStopped = false;

  bool get isReady => report.phase == FetchPhase.waiting && rest == null;

  FetchReport note(FetchPhase phase, [FetchProblem? problem]) =>
      report = FetchReport(name: order.name, phase: phase, received: received, total: total, problem: problem);

  void beginAnew({int tries = 0}) {
    rest?.cancel();
    rest = null;
    this.tries = tries;
    note(FetchPhase.waiting);
  }

  void stop() {
    isStopped = true;
    rest?.cancel();
    onStop?.call();
  }
}

class _Trouble implements Exception {
  const _Trouble(this.problem);

  final FetchProblem problem;
}
