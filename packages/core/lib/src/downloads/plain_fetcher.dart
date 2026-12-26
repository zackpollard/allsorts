import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../playback/growing_list.dart';
import '../playback/stream_facts.dart';
import '../ports.dart';
import 'conversion_ends.dart';
import 'mp4/piece_joiner.dart';
import 'piece_file.dart';
import 'piece_list.dart';

/// How long to wait after a file could not be had [tries] times in a row.
Duration fetchPause(int tries) {
  final doublings = min(tries - 1, 16);
  final pause = fetchFirstPause * (1 << doublings);
  return pause < fetchLongestPause ? pause : fetchLongestPause;
}

/// Fetches files for as long as the app runs, for devices that have nothing of their own to do it with.
///
/// What there is of a file that is not whole has a name of its own with the size in it. So it goes on from there after
/// a restart, unless the server has another file by then. One whose size nobody knows begins again, unless it comes in
/// pieces.
class PlainFetcher implements Fetcher {
  /// [isLineCostly] is for devices that also have a mobile network. [countAhead] says how many bytes of a file are on the
  /// device already, after what is in [folder], and [isHere] whether those from a place on are among them.
  PlainFetcher({
    required DownloadFolder folder,
    required FileSource source,
    required Logger logger,
    required DateTime Function() now,
    bool Function()? isLineCostly,
    int Function(String name, {required int from})? countAhead,
    bool Function(String name, int place)? isHere,
  }) : _folder = folder,
       _source = source,
       _logger = logger,
       _now = now,
       _isLineCostly = isLineCostly ?? (() => false),
       _countAhead = countAhead ?? ((_, {required from}) => 0),
       _isHere = isHere ?? ((_, _) => false);

  final DownloadFolder _folder;
  final FileSource _source;
  final Logger _logger;
  final DateTime Function() _now;
  final bool Function() _isLineCostly;
  final int Function(String name, {required int from}) _countAhead;
  final bool Function(String name, int place) _isHere;
  final _reports = StreamController<FetchReport>.broadcast(sync: true);
  late final _ends = ConversionEnds(folder: _folder, source: _source, logger: _logger, now: _now, pause: fetchPause);

  /// In the order they are to be fetched in.
  var _files = <String, _File>{};

  /// Those under way, also when nobody wants them any more, until nothing more is written.
  final _busy = <String, _File>{};
  int _wants = 0;

  /// How many the server was asked for so far.
  int _conversions = 0;

  @override
  Stream<FetchReport> get reports => _reports.stream;

  @override
  Future<List<FetchReport>> recall() async => [for (final file in _files.values) file.report];

  @override
  Future<void> want(List<FetchOrder> orders) async {
    // Whoever wants one of these again has thrown it away.
    _files.removeWhere((_, file) => file.report.phase == FetchPhase.done);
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
          _ => _File(order, received: order.canGoOn ? present[partOf(order)] ?? 0 : 0),
        },
    };
    known.values.where((file) => _files[file.order.name] != file).forEach((file) => file.stop());
    await _clearUp(present.keys);
    unawaited(_ends.recall());
    _startNext();
  }

  @override
  Future<void> retry({Set<String>? names}) async {
    unawaited(_ends.retry());
    for (final file in _files.values.where((file) => file.report.problem != null)) {
      if (names?.contains(file.order.name) ?? true) {
        file.beginAnew();
      }
    }
    _startNext();
  }

  /// Throws away what was begun of files that nobody wants, or that have become others.
  Future<void> _clearUp(Iterable<String> present) async {
    final parts = {
      ConversionEnds.fileName,
      for (final file in _files.values.followedBy(_busy.values)) partOf(file.order),
    };
    for (final name in present.where((name) => name.endsWith(unfinishedEnding) && !parts.contains(name))) {
      await _folder.delete(name);
    }
  }

  static String partOf(FetchOrder order) =>
      [order.name, if (order.size case final int size) '.$size', unfinishedEnding].join();

  void _startNext() {
    // The server converts a film for minutes, and a song for seconds.
    for (final lane in FetchLane.values.reversed) {
      _files.values
          .where((file) => file.order.lane == lane && _mayStart(file))
          .forEach((file) => unawaited(_fetch(file)));
    }
  }

  bool _mayStart(_File file) {
    final FetchOrder(:name, :lane, :isInPieces) = file.order;
    // The name may still be in use for an order that was replaced.
    return file.isReady &&
        !file.order.isPaused &&
        !_busy.containsKey(name) &&
        _busy.values.where((other) => other.order.lane == lane).length < lane.atOnce &&
        // Others may be watching something that the same server converts.
        !(isInPieces && _busy.values.any((other) => other.order.isInPieces));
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
    } on PlaceGone {
      _rest(file, FetchProblem.placeGone);
    } on TooLargeForPlace {
      _rest(file, FetchProblem.tooLarge);
    } on ServerUnreachable catch (error) {
      _logger.debug('A file stopped at ${file.received}: $error');
      _rest(file, FetchProblem.serverAway);
    } on Exception catch (error, stack) {
      _logger.error('Could not fetch a file', error, stack);
      _rest(file, FetchProblem.serverAway);
    }
    final isOver = switch (_files[name]) {
      null => true,
      final other => partOf(other.order) != partOf(file.order),
    };
    if (isOver) {
      // It may have been whole at the very moment it was stopped.
      for (final left in [partOf(file.order), if (file.isStopped) name]) {
        await _folder.delete(left).onError<Exception>((error, _) => _logger.debug('Left behind: $error'));
      }
    }
    // Another file of that name may only begin now, or it would go as well.
    _busy.remove(name);
    _startNext();
  }

  /// Returns whether all of it is there. If not, somebody has stopped it.
  Future<bool> _receive(_File file) async {
    final name = file.order.name;
    if (await _folder.getSize(name) != null) {
      return true;
    }

    try {
      await _receiveAll(file);
    } on NoRoomLeft {
      await _receiveElsewhere(file, orElse: const NoRoomLeft());
    } on TooLargeForPlace {
      await _receiveElsewhere(file, orElse: const TooLargeForPlace());
    }
    if (file.isStopped) {
      return false;
    }

    await _folder.rename(partOf(file.order), name);
    return true;
  }

  Future<void> _receiveAll(_File file) => file.order.isInPieces ? _receivePieces(file) : _receiveWhole(file);

  /// Where it was begun nothing more goes. Goes on where somebody wants files by now, if that is another place with room for
  /// all of it. Throws [orElse] if not.
  Future<void> _receiveElsewhere(_File file, {required Exception orElse}) async {
    final all = file.total ?? file.received;
    if (await _folder.getRoom() - all < roomToKeep || !await _folder.move(partOf(file.order))) {
      throw orElse;
    }

    await _receiveAll(file);
  }

  Future<void> _receiveWhole(_File file) async {
    final FetchOrder(:uri, :size) = file.order;
    final part = partOf(file.order);
    file.received = await _folder.getSize(part) ?? 0;
    if (size == null || file.received > size) {
      await _begin(file);
    }
    if (size == null || file.received < size) {
      await _checkWay(file);
      final answer = await _open(file, uri, start: file.received);
      try {
        await _check(file, answer);
      } on Exception {
        _refuse(answer);
        rethrow;
      }
      await _write(file, answer.bytes);
    }
    if (file.received == 0 && !file.isStopped) {
      await _folder.write(part, Uint8List(0));
    }
  }

  /// Has the server make pieces of a video, and fetches these. It may forget at any time what it was doing.
  Future<void> _receivePieces(_File file) async {
    final pings = Timer.periodic(conversionPingInterval, (_) => unawaited(_ping(file)));
    try {
      while (!await _join(file)) {
        await _begin(file);
      }
    } finally {
      pings.cancel();
      _endConversion(file);
    }
  }

  /// Puts what is missing behind what there is of a file. Returns false when nothing can go behind it, because the server
  /// converts in another way by now.
  Future<bool> _join(_File file) async {
    final part = partOf(file.order);
    final recalled = await PieceFile.recall(_folder, part);
    // The app was ended before it could tell the server.
    file.conversion ??= recalled?.conversion;
    var list = await _convert(file);
    final canGoOn = recalled != null && (recalled.hasPictures || list.length > longestSong);
    final made = canGoOn ? recalled : await PieceFile.begin(_folder, part, await _getHead(file, list));
    await made.noteConversion(file.conversion!);
    var isSameKind = made.isEmpty;
    // How many pieces before the likely one it looks for the place to go on from. Null while it just goes on.
    var back = made.isEmpty ? null : 0;
    var next = back == null ? 0 : list.findBefore(made.endsAt);
    var first = next;
    var searches = 0;
    while (!made.isOver && list.goesOn(next, first: first, end: made.endsAt)) {
      if (next >= list.count && !list.isWhole) {
        list = await _awaitMore(file, list);
        if (file.isStopped) {
          return true;
        }

        continue;
      }

      file
        ..received = made.size
        ..total = _estimate(file.order, made, list);
      _tellNow(file);
      await _checkWay(file);
      final piece = await _open(file, list[next]);
      // Only now does the server have the head that belongs to them.
      if (!isSameKind && !made.isOf(await _getHead(file, list))) {
        _refuse(piece);
        return false;
      }

      isSameKind = true;
      final reader = made.read(startsAt: list.startOf(next), isSought: back != null);
      await _write(file, reader.read(piece.bytes));
      if (file.isStopped) {
        return true;
      }

      file.made ??= made.facts;

      switch (reader.use) {
        case PieceUse.next:
          (back, searches) = (null, 0);
          next++;
        case PieceUse.known when next < list.count || searches++ < pieceSearchLimit:
          next++;
        case PieceUse.apart when searches++ < pieceSearchLimit:
          back = switch (back) {
            null => 0,
            0 => 1,
            final int far => 2 * far,
          };
          // Among those of the last one the server would not know which are finished.
          list = await _convert(file);
          await made.noteConversion(file.conversion!);
          first = next = list.findBefore(made.endsAt, back: back);
        case _:
          throw const ServerUnreachable('No piece goes on where the last one ended');
      }
    }
    await made.finish();
    file
      ..received = made.size
      ..made = made.facts;
    return true;
  }

  /// Has the server begin anew, under another name each time.
  Future<PieceList> _convert(_File file) async {
    _endConversion(file);
    await _checkWay(file);
    await _checkOriginal(file);
    final uri = file.order.uri;
    final conversion = '${uri.queryParameters['DeviceId']}-${_now().millisecondsSinceEpoch}-${++_conversions}';
    final entry = uri.replace(query: '${uri.query}&PlaySessionId=$conversion');
    final address = findPieceList(await _getText(file, entry), of: entry);
    // Whatever is asked for from here on may have it begin.
    file.conversion = conversion;
    return PieceList.read(await _getText(file, address), of: address);
  }

  /// To someone who may not have sound converted the server hands out all the same what was asked for, with the sound as it
  /// is. This device cannot play that, or it would have asked for it.
  Future<Uint8List> _getHead(_File file, PieceList list) async {
    final head = await _get(file, list.head);
    return PieceFile.isAskedFor(head, file.order.uri) ? head : throw const _Trouble(FetchProblem.notAllowed);
  }

  /// The same list once there is more in it.
  Future<PieceList> _awaitMore(_File file, PieceList list) async {
    for (var waited = Duration.zero; waited < fetchAnswerLimit && !file.isStopped; waited += growingListPause) {
      await Future<void>.delayed(growingListPause);
      final later = PieceList.read(await _getText(file, list.uri), of: list.uri);
      if (later.isWhole || later.count > list.count) {
        return later;
      }
    }
    return file.isStopped ? list : throw const ServerUnreachable('Makes no more pieces');
  }

  /// Under the same address the server makes pieces of whatever it has by now. So this asks for the last byte of what it
  /// had. It may well have pieces of something that it does not hand out as a file.
  Future<void> _checkOriginal(_File file) async {
    final original = file.order.original;
    if (original == null) {
      return;
    }

    final answer = await _ask(file, original.uri, start: original.size - 1);
    _refuse(answer);
    final isOther = switch (answer.statusCode) {
      200 || 206 => answer.total != null && answer.total != original.size,
      final status => status == 416,
    };
    if (isOther) {
      throw const _Trouble(FetchProblem.changed);
    }
  }

  void _endConversion(_File file) {
    if (_addressOf(file, '../../Videos/ActiveEncodings') case final Uri address) {
      unawaited(_ends.tell(address, authorization: file.order.authorization));
    }
    file.conversion = null;
  }

  Future<void> _ping(_File file) async {
    final address = _addressOf(file, '../../Sessions/Playing/Ping');
    if (address == null) {
      return;
    }

    try {
      await _source.tell('POST', address, authorization: file.order.authorization);
    } on ServerUnreachable catch (error) {
      _logger.debug('The server was not told that somebody still waits: $error');
    }
  }

  /// Where to tell the server something about what it makes of a file. Null while it makes nothing.
  static Uri? _addressOf(_File file, String path) {
    final uri = file.order.uri;
    final query = {'deviceId': uri.queryParameters['DeviceId'], 'playSessionId': file.conversion};
    return file.conversion == null ? null : uri.resolve(path).replace(queryParameters: query);
  }

  static int? _estimate(FetchOrder order, PieceFile made, PieceList list) {
    if (!made.isEmpty && list.isWhole) {
      return max(made.size, made.size * list.length.inMilliseconds ~/ max(1, made.endsAt.inMilliseconds));
    }

    final about = order.about;
    return about == null ? null : max(about, made.size);
  }

  Future<String> _getText(_File file, Uri uri) async => utf8.decode(await _get(file, uri));

  Future<Uint8List> _get(_File file, Uri uri) async {
    final answer = await _open(file, uri);
    final bytes = await answer.bytes.toList().timeout(
      fetchSilenceLimit,
      onTimeout: () => throw const ServerUnreachable('Nothing more came'),
    );
    return Uint8List.fromList([for (final block in bytes) ...block]);
  }

  Future<FileAnswer> _ask(_File file, Uri uri, {required int start}) => _source
      .open(uri, authorization: file.order.authorization, start: start)
      .timeout(fetchAnswerLimit, onTimeout: () => throw const ServerUnreachable('No answer'));

  Future<FileAnswer> _open(_File file, Uri uri, {int start = 0}) async {
    final answer = await _ask(file, uri, start: start);
    try {
      _checkStatus(answer.statusCode);
    } on Exception {
      _refuse(answer);
      rethrow;
    }
    return answer;
  }

  static void _refuse(FileAnswer answer) => unawaited(answer.bytes.listen(null).cancel());

  Future<void> _checkWay(_File file) async {
    _checkLine(file);
    await _checkRoom(file);
  }

  Future<void> _begin(_File file) async {
    await _folder.delete(partOf(file.order));
    file
      ..received = 0
      ..made = null;
  }

  static void _checkStatus(int statusCode) {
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
  }

  /// Whether what comes now is the rest of the file, or all of it.
  Future<void> _check(_File file, FileAnswer answer) async {
    final FileAnswer(:start, :total) = answer;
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
    var sinceCheck = 0;
    try {
      while (!file.isStopped &&
          await bytes.moveNext().timeout(
            fetchSilenceLimit,
            onTimeout: () => throw const ServerUnreachable('Nothing more came'),
          )) {
        block.add(bytes.current);
        if (file.received + block.length > (file.limit ?? double.infinity)) {
          block.clear();
          throw const _Trouble(FetchProblem.changed);
        }

        if (block.length >= fetchBlockBytes) {
          sinceCheck += block.length;
          await _writeDown(file, block);
          // An answer can outlive the network it began on.
          _checkLine(file);
          if (sinceCheck >= roomCheckBytes) {
            sinceCheck = 0;
            await _checkRoom(file);
          }
          _tellNow(file);
        }
      }
    } finally {
      unawaited(bytes.cancel());
      await _writeDown(file, block);
    }
    if (!file.isStopped && file.received != (file.limit ?? file.received)) {
      throw ServerUnreachable('Ended at ${file.received} of ${file.limit}');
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
    if (_isLineCostly() && !file.order.mayCost && !_isHere(file.order.name, file.received)) {
      throw const _Trouble(FetchProblem.costlyNetwork);
    }
  }

  Future<void> _checkRoom(_File file) async {
    final needed = (file.total ?? 0) - file.received - _countAhead(file.order.name, from: file.received);
    if (await _folder.getRoom(of: partOf(file.order)) - needed < roomToKeep) {
      throw const NoRoomLeft();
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
  _File(this.order, {required this.received}) : total = order.size ?? order.about;

  final FetchOrder order;
  int received;

  /// Only a guess for one that comes in pieces.
  int? total;

  int? get limit => order.isInPieces ? null : total;

  /// Under which name the server makes the pieces of it.
  String? conversion;

  /// See [FetchReport.made].
  StreamFacts? made;

  /// How often in a row nothing came of it.
  int tries = 0;
  late FetchReport report = note(FetchPhase.waiting);
  DateTime? toldAt;

  /// Runs while it waits to be tried again.
  Timer? rest;
  void Function()? onStop;
  bool isStopped = false;

  bool get isReady => report.phase == FetchPhase.waiting && rest == null;

  FetchReport note(FetchPhase phase, [FetchProblem? problem]) => report = FetchReport(
    name: order.name,
    phase: phase,
    received: received,
    total: total,
    problem: problem,
    made: made,
  );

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
