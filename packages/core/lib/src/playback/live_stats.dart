import 'dart:async';
import 'dart:math';

import '../constants.dart';
import '../observable.dart';
import 'buffer_gauge.dart';
import 'capabilities.dart';
import 'file_gauge.dart';
import 'growing_list.dart';
import 'growing_session.dart';
import 'player.dart';

/// One look at how a video comes in. What is unknown is null.
class LiveSample {
  const LiveSample({
    required this.at,
    this.incoming,
    this.averageIncoming,
    this.bitrate,
    this.behindLive,
    this.buffered,
  });

  final DateTime at;

  /// Bits per second that reached this device since the look before.
  final int? incoming;

  /// The same over some [incomingSpan], for people to read. Unknown for the first moments after a new start.
  final int? averageIncoming;

  /// Bits per second a video that is still being made really has, from the sizes and lengths of its newest pieces.
  final int? bitrate;

  /// From the picture on screen to the newest there is on the server, of a video that is still being made.
  final Duration? behindLive;
  final Duration? buffered;
}

/// A file that is played as it is.
typedef WholeFile = ({int bitrate, Duration length});

/// What is on at the moment of a look. [videoId] is null when nothing is, [jumps] while the player is on its way to
/// another place, and [file] when it is not a whole one.
typedef LiveView = ({String? videoId, PlayerSession? session, int? jumps, WholeFile? file});

/// Follows how a video comes in, for someone who wants to know why it stops. Where too little reaches this device, the
/// buffer shrinks. Of a channel or a running recording the server itself can get too little: then the way to live
/// shrinks as well.
///
/// Costs nothing until someone calls [measure], about every [liveStatsRefresh].
class LiveStats {
  /// [room] is what [PlaybackCapabilities.room] says, and [isStalled] whether the picture stands still although it
  /// should not.
  LiveStats({
    required LiveView Function() find,
    required bool Function() isStalled,
    required PlaylistRelay? relay,
    required DateTime Function() now,
    PlayerRoom? room,
  }) : _find = find,
       _isStalled = isStalled,
       _relay = relay,
       _now = now,
       _room = room;

  final LiveView Function() _find;
  final bool Function() _isStalled;
  final PlaylistRelay? _relay;
  final DateTime Function() _now;
  final PlayerRoom? _room;

  /// The last [liveStatsWindow] of looks, oldest first. Empty when nothing is on.
  final samples = Observable<List<LiveSample>>(const []);

  String? _videoId;
  bool _isMeasuring = false;
  bool _isWeighing = false;
  ({LiveView view, int bytes, DateTime at})? _received;
  ({LiveView view, BufferGauge pieces, FileGauge file})? _buffer;

  /// The bytes in the newest pieces. Null where the server did not say.
  final _sizes = <Uri, int?>{};

  /// Takes one look. Does nothing while the last one still runs, and never throws.
  Future<void> measure() async {
    if (_isMeasuring) {
      return;
    }

    _isMeasuring = true;
    try {
      await _measure();
    } finally {
      _isMeasuring = false;
    }
  }

  Future<void> _measure() async {
    final view = _find();
    if (view.videoId != _videoId) {
      _videoId = view.videoId;
      _received = null;
      _sizes.clear();
      samples.value = const [];
    }
    if (view.videoId == null) {
      return;
    }

    final session = view.session;
    final position = await _ask(session?.getPosition);
    // Counted last, because the player may take long to answer and the count has to be from the same moment.
    final arrival = await _ask(session?.getArrival);
    // Whatever was asked belongs to something else by now.
    if (_find() != view) {
      return;
    }

    final at = _now();
    final growing = session is GrowingSession ? session : null;
    final edge = growing?.edge;
    final pieces = [...?growing?.newest(liveBitrateSpan)];
    unawaited(_weighNext(pieces));
    // The clock of a TV can be put right at any moment.
    final before = samples.value.where((look) => look.at.isBefore(at) && at.difference(look.at) <= liveStatsWindow);
    final incoming = _getIncoming(view, arrival?.received, at);
    final bitrate = _getBitrate(pieces);
    final sample = LiveSample(
      at: at,
      incoming: incoming,
      averageIncoming: _Stretch.endingWith([...before, LiveSample(at: at, incoming: incoming)]).getAverage(),
      bitrate: bitrate,
      behindLive: edge == null || position == null || view.jumps == null ? null : _atLeastZero(edge - position),
      buffered: arrival?.buffered ?? _gaugeBuffer(view, arrival, position, bitrate, at),
    );
    samples.value = [...before, sample];
  }

  /// Players that are going away answer with an error.
  Future<T?> _ask<T>(Future<T> Function()? question) async {
    try {
      return await question?.call();
    } on PlayerException {
      return null;
    }
  }

  /// After a jump or with a new player, much comes in at once that says nothing about the time before. And when nobody
  /// looked for a while, nobody knows when it came.
  int? _getIncoming(LiveView view, int? bytes, DateTime at) {
    final last = _received;
    _received = bytes == null || view.jumps == null ? null : (view: view, bytes: bytes, at: at);
    if (bytes == null || last == null || last.view != view || bytes < last.bytes || !at.isAfter(last.at)) {
      return null;
    }

    final passed = at.difference(last.at);
    return passed > liveStatsGap ? null : _perSecond(bytes - last.bytes, passed);
  }

  /// For players that do not say how much they have. After a jump they start over.
  Duration? _gaugeBuffer(LiveView view, Arrival? arrival, Duration? position, int? bitrate, DateTime at) {
    if (view.jumps == null || _buffer?.view != view) {
      _buffer = (view: view, pieces: BufferGauge(), file: FileGauge());
    }
    final (session, received) = (view.session, arrival?.received);
    if (received == null || position == null) {
      return null;
    }
    if (session is! GrowingSession) {
      final (file, waiting, room) = (view.file, arrival?.waiting, _room);
      return file == null || waiting == null || room == null
          ? null
          : _buffer!.file.measure(
              at: at,
              received: received,
              waiting: waiting,
              position: position,
              isStalled: _isStalled(),
              bitrate: file.bitrate,
              length: file.length,
              room: room,
            );
    }

    final (list, listedAt, piecesAhead) = (session.list, session.listedAt, session.piecesAhead);
    return list == null || listedAt == null || piecesAhead == null
        ? null
        : _buffer!.pieces.measure(
            at: at,
            received: received,
            position: position,
            list: list,
            listedAt: listedAt,
            bitrate: bitrate,
            piecesAhead: piecesAhead,
            isNewestLoaded: session.isNewestOld,
          );
  }

  int? _getBitrate(List<VideoPiece> pieces) {
    var bytes = 0;
    var length = Duration.zero;
    for (final piece in pieces) {
      if (_sizes[piece.uri] case final int size) {
        bytes += size;
        length += piece.length;
      }
    }
    return length > Duration.zero ? _perSecond(bytes, length) : null;
  }

  /// Asks for the size of one piece per look, the newest first. Nobody waits for the answer: on a slow line it
  /// takes long, and that is when the looks matter most.
  Future<void> _weighNext(List<VideoPiece> pieces) async {
    final relay = _relay;
    final next = pieces.where((piece) => !_sizes.containsKey(piece.uri)).firstOrNull;
    if (relay == null || next == null || _isWeighing) {
      return;
    }

    _isWeighing = true;
    final size = await _ask(() => relay.getSize(next.uri));
    _isWeighing = false;
    _sizes
      ..removeWhere((uri, _) => !pieces.any((piece) => piece.uri == uri))
      ..[next.uri] = size;
  }

  static int _perSecond(int bytes, Duration time) =>
      (bytes * 8 * Duration.microsecondsPerSecond / time.inMicroseconds).round();

  static Duration _atLeastZero(Duration duration) => duration.isNegative ? Duration.zero : duration;
}

/// Looks without a gap between them, so that what came in from one to another is known.
class _Stretch {
  /// Goes back as far as it can.
  _Stretch.endingWith(List<LiveSample> looks)
    : _looks = looks.sublist(max(0, looks.lastIndexWhere((look) => look.incoming == null)));

  final List<LiveSample> _looks;
  late final _last = _looks.length - 1;

  /// Less than this between two looks is as good as nothing, such as the list of the pieces.
  late final _little = _getRate(0, _last) / 4;

  /// What came in per second, for people to read. Null when there is too little to go by.
  ///
  /// Pieces come one at a time with nothing in between, so over a fixed time there would be one more of them at one
  /// moment than at the next. This goes from the moment a piece began to come to the moment another did.
  int? getAverage() {
    var (end, span) = (_last, incomingSpan.inSeconds);
    final starts = [
      for (var look = 1; look < _last; look++)
        if (_looks[look].incoming! <= _little && _looks[look + 1].incoming! > _little) look,
    ];
    final newest = starts.lastOrNull ?? 0;
    final oldest = starts.lastWhere((start) => _count(start, newest) >= span, orElse: () => starts.firstOrNull ?? 0);
    if (_count(oldest, newest) >= shortestIncomingSpan.inSeconds) {
      span = _count(oldest, newest);
      var longestWait = 0;
      for (var next = starts.indexOf(oldest) + 1; next < starts.length; next++) {
        longestWait = max(longestWait, _count(starts[next - 1], starts[next]));
      }
      // Once the next piece is late, the time without it counts as well.
      if (_count(newest, _last) <= longestWait + 1) {
        end = newest;
      }
    }
    var start = end;
    while (start > 0 && _count(start, end) < span) {
      start--;
    }
    return _count(start, end) < shortestIncomingSpan.inSeconds ? null : _getRate(start, end).round();
  }

  /// The seconds between two looks. A look never comes at the exact moment.
  int _count(int from, int to) => _getSeconds(from, to).round();

  double _getSeconds(int from, int to) =>
      _looks[to].at.difference(_looks[from].at).inMicroseconds / Duration.microsecondsPerSecond;

  double _getRate(int from, int to) {
    var bits = 0.0;
    for (var look = from + 1; look <= to; look++) {
      bits += _looks[look].incoming! * _getSeconds(look - 1, look);
    }
    return from < to ? bits / _getSeconds(from, to) : 0;
  }
}
