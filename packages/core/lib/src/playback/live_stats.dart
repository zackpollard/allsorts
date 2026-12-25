import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import 'buffer_gauge.dart';
import 'capabilities.dart';
import 'conversion_progress.dart';
import 'file_gauge.dart';
import 'piece_gauge.dart';
import 'growing_list.dart';
import 'growing_session.dart';
import 'player.dart';
import 'supply_guess.dart';

/// One look at how a video comes in. What is unknown is null.
class LiveSample {
  const LiveSample({
    required this.at,
    this.incoming,
    this.averageIncoming,
    this.busy,
    this.bitrate,
    this.behindLive,
    this.position,
    this.buffered,
    this.least,
  });

  LiveSample withBuffered(Duration? buffered) => LiveSample(
    at: at,
    incoming: incoming,
    averageIncoming: averageIncoming,
    busy: busy,
    bitrate: bitrate,
    behindLive: behindLive,
    position: position,
    buffered: buffered,
    least: least,
  );

  final DateTime at;

  /// Bits per second that reached this device since the look before.
  final int? incoming;

  /// The same over some [incomingSpan], for people to read. Unknown for the first moments after a new start.
  final int? averageIncoming;

  /// The share of the time since the look before in which something was coming in.
  final double? busy;

  /// Bits per second a video that is still being made really has, from the sizes and lengths of its newest pieces.
  final int? bitrate;

  /// From the picture on screen to the newest there is on the server, of a video that is still being made.
  final Duration? behindLive;
  final Duration? position;

  /// How much waits to be shown. Null where nobody can say for certain.
  final Duration? buffered;

  /// About how much waits to be shown at least, also where that is only a guess.
  final Duration? least;

  /// Up to where the video has come in, going by [least].
  Duration? get loaded => switch ((position, least)) {
    (final position?, final least?) => position + least,
    _ => null,
  };
}

/// A video that has an end. [isWhole] says that it is played as it is, and not in pieces that the server makes of it.
/// [bitrate] is how much it needs at most in the second case, and [speed] how fast it is played.
typedef FinishedVideo = ({int? bitrate, Duration length, double speed, bool isWhole});

/// What is on at the moment of a look. [videoId] is null when nothing is, [jumps] while the player is on its way to
/// another place, and [finished] for a video that is still being made.
typedef LiveView = ({String? videoId, PlayerSession? session, int? jumps, FinishedVideo? finished});

/// Follows how a video comes in, for someone who wants to know why it stops. Where too little reaches this device, the
/// buffer shrinks. Of a channel or a running recording the server itself can get too little: then the way to live
/// shrinks as well.
///
/// Of a video that has an end, [keepUp] notes how it comes in all the time, which costs next to nothing. So whoever opens
/// the view after the picture stopped sees why it did. All else takes someone who calls [measure].
class LiveStats {
  /// [room] is what [PlaybackCapabilities.room] says, [isStalled] whether the picture stands still although it should
  /// not, and [findStarts] where the pieces begin that the server makes of what is on. [countOthers] says how many bytes
  /// this device has fetched from the server that the player knows nothing of.
  LiveStats({
    required LiveView Function() find,
    required bool Function() isStalled,
    required PlaylistRelay? relay,
    required DateTime Function() now,
    Future<List<Duration>> Function()? findStarts,
    int Function()? countOthers,
    PlayerRoom? room,
  }) : _find = find,
       _isStalled = isStalled,
       _relay = relay,
       _now = now,
       _findStarts = findStarts,
       _countOthers = countOthers,
       _room = room;

  final LiveView Function() _find;
  final bool Function() _isStalled;
  final PlaylistRelay? _relay;
  final DateTime Function() _now;
  final Future<List<Duration>> Function()? _findStarts;
  final int Function()? _countOthers;
  final PlayerRoom? _room;

  /// Kept here and not by whoever looks, so that it is known at once when they look again.
  late final conversion = ConversionProgress(now: _now);

  /// The last [liveStatsWindow] of looks, oldest first. Empty when nothing is on.
  final samples = Observable<List<LiveSample>>(const []);

  String? _videoId;
  bool _isMeasuring = false;
  bool _isWeighing = false;
  ({LiveView view, int bytes, Duration? busy, DateTime at})? _received;
  ({LiveView view, BufferGauge growing, FileGauge whole, SupplyGuess guess})? _buffer;

  /// A video in pieces takes a list of them to work out, and how far the server has come with it. Nobody asks for these
  /// until someone looks. Until then, there is only what was seen in the last [liveStatsMemory].
  PieceGauge? _pieces;
  final _seen = ListQueue<_Look>();

  /// What came in for the player and for others by the last look. The device counts what comes a little before we do.
  ({int player, int others}) _counted = (player: 0, others: 0);
  DateTime? _listAskedAt;
  ({Duration upTo, DateTime at})? _made;

  /// The bytes in the newest pieces. Null where the server did not say.
  final _sizes = <Uri, int?>{};

  LiveView get view => _find();

  /// Takes what the server says about its work on what was on when it was asked. Before the first picture it may not have
  /// begun, and of a video that has no end yet it cannot tell how far it is.
  void hear(TranscodingInfo? answer, {required LiveView asked}) {
    if (asked != _find()) {
      return;
    }
    if (asked case (session: final session?, jumps: final jumps?, finished: final video?, videoId: _)) {
      conversion.hear(answer, place: (session, jumps), length: video.length);
    }
  }

  /// Takes a look at a video that has an end, unless there just was one. Asks the server for nothing, and never throws.
  /// Where the quality [isJudged] by it, that is sooner after the last one when nobody knows any more how much there is.
  Future<void> keepUp({bool isJudged = false}) async {
    final view = _find();
    if (view.session is GrowingSession) {
      return;
    }

    final isInDoubt = isJudged && view.finished?.isWhole == false && (_buffer?.guess.isOld ?? false);
    await _look(soonest: isInDoubt ? _soonest ~/ 2 : _soonest);
  }

  /// Takes a look for someone who watches, and learns from the server what that needs. The server has a video that it
  /// converts ready up to [made], if anyone knows.
  Future<void> measure({Duration? made}) async {
    _made = made == null ? null : (upTo: made, at: _now());
    await _look();
    final view = _find();
    if (view.session case final GrowingSession session) {
      unawaited(_weighNext([...session.newest(liveBitrateSpan)]));
    }
    unawaited(_beginPieces(view));
  }

  Future<void> _look({Duration? soonest}) async {
    if (_isMeasuring || _isRecent(soonest ?? _soonest)) {
      return;
    }

    _isMeasuring = true;
    try {
      await _measure();
    } finally {
      _isMeasuring = false;
    }
  }

  /// Whoever asks for looks has a clock of their own, and they do not beat as one.
  static final _soonest = liveStatsRefresh * 0.75;

  bool _isRecent(Duration soonest) {
    final last = samples.value.lastOrNull;
    if (last == null || _find().videoId != _videoId) {
      return false;
    }

    final passed = _now().difference(last.at);
    return !passed.isNegative && passed < soonest;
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
    // On its way to another place, a player may answer only once it is there.
    final position = view.jumps == null ? null : await _askPlayer(session?.getPosition);
    // Counted last, because the player may take long to answer and the count has to be from the same moment.
    final arrival = await _askPlayer(session?.getArrival);
    // Whatever was asked belongs to something else by now.
    if (_find() != view) {
      return;
    }

    final at = _now();
    final growing = session is GrowingSession ? session : null;
    final edge = growing?.edge;
    final pieces = [...?growing?.newest(liveBitrateSpan)];
    // The clock of a TV can be put right at any moment.
    final before = samples.value.where((look) => look.at.isBefore(at) && at.difference(look.at) <= liveStatsWindow);
    final (:incoming, :busy) = _getIncoming(view, arrival, at);
    final bitrate = _getBitrate(pieces);
    final (:buffered, :least) = _gaugeBuffer(view, arrival, position, bitrate, incoming, at);
    final sample = LiveSample(
      at: at,
      incoming: incoming,
      busy: busy,
      averageIncoming: _Stretch.endingWith([...before, LiveSample(at: at, incoming: incoming)]).getAverage(),
      bitrate: bitrate,
      behindLive: edge == null || position == null || view.jumps == null ? null : _atLeastZero(edge - position),
      position: position,
      buffered: buffered,
      least: least,
    );
    samples.value = [...before, sample];
  }

  /// Nobody waits for a player that is too busy to answer.
  Future<T?> _askPlayer<T>(Future<T> Function()? question) async {
    Never giveUp() => throw const PlayerException('No answer');
    return question == null ? null : _ask(() => question().timeout(positionLimit, onTimeout: giveUp));
  }

  /// Players that are going away answer with an error.
  Future<T?> _ask<T>(Future<T> Function() question) async {
    try {
      return await question();
    } on PlayerException {
      return null;
    }
  }

  /// After a jump or with a new player, much comes in at once that says nothing about the time before. And when nobody
  /// looked for a while, nobody knows when it came.
  ({int? incoming, double? busy}) _getIncoming(LiveView view, Arrival? arrival, DateTime at) {
    const nothing = (incoming: null, busy: null);
    final (last, bytes, busy) = (_received, arrival?.received, arrival?.busy);
    _received = bytes == null || view.jumps == null ? null : (view: view, bytes: bytes, busy: busy, at: at);
    if (bytes == null || last == null || last.view != view || bytes < last.bytes || !at.isAfter(last.at)) {
      return nothing;
    }

    final passed = at.difference(last.at);
    return passed > liveStatsGap
        ? nothing
        : (
            incoming: _perSecond(bytes - last.bytes, passed),
            busy: busy == null || last.busy == null
                ? null
                : min(1, (busy - last.busy!).inMicroseconds / passed.inMicroseconds),
          );
  }

  /// For players that do not say how much they have. After a jump they start over.
  ({Duration? buffered, Duration? least}) _gaugeBuffer(
    LiveView view,
    Arrival? arrival,
    Duration? position,
    int? bitrate,
    int? incoming,
    DateTime at,
  ) {
    if (arrival?.buffered case final Duration buffered) {
      return (buffered: buffered, least: buffered);
    }

    if (view.jumps == null || _buffer?.view != view) {
      _buffer = (view: view, growing: BufferGauge(), whole: FileGauge(), guess: SupplyGuess());
      _pieces = null;
      _seen.clear();
      _listAskedAt = null;
      _counted = (player: 0, others: 0);
    }
    final session = view.session;
    final counted = arrival?.received;
    if (counted == null || position == null) {
      return (buffered: null, least: null);
    }

    final others = ((_countOthers?.call() ?? 0) * lineOverhead).round();
    final received = others == _counted.others ? counted - others : max(_counted.player, counted - others);
    _counted = (player: received, others: others);
    if (view.finished case final video?) {
      final buffered = _gaugeFinished(video, arrival?.waiting, received, position, at);
      final (room, bitrate, isWhole) = (_room, video.bitrate, video.isWhole);
      final least = room == null || bitrate == null
          ? null
          : _buffer!.guess.measure(
              known: buffered,
              received: received,
              position: position,
              isStalled: _isStalled(),
              // What waits in the connection says so of a file.
              isResting: !isWhole && incoming != null && incoming <= restingRate,
              bitrate: bitrate,
              ahead: isWhole ? room.holds(bitrate) : room.pieces,
            );
      return (buffered: buffered, least: least);
    }
    if (session is! GrowingSession) {
      return (buffered: null, least: null);
    }

    final (list, listedAt, piecesAhead) = (session.list, session.listedAt, session.piecesAhead);
    final buffered = list == null || listedAt == null || piecesAhead == null
        ? null
        : _buffer!.growing.measure(
            at: at,
            received: received,
            position: position,
            list: list,
            listedAt: listedAt,
            bitrate: bitrate,
            piecesAhead: piecesAhead,
            isNewestLoaded: session.isNewestOld,
          );
    return (buffered: buffered, least: buffered);
  }

  /// The list of the pieces takes a moment on a slow line, and nobody waits for it.
  Future<void> _beginPieces(LiveView view) async {
    final (video, findStarts) = (view.finished, _findStarts);
    final askedAt = _listAskedAt;
    final isDue = askedAt == null || _now().difference(askedAt).abs() >= pieceListRest;
    final isWanted = _buffer?.view == view && view.jumps != null && _pieces == null && _recentlyMade != null;
    if (video == null || video.isWhole || _room == null || findStarts == null || !isWanted || !isDue) {
      return;
    }

    _listAskedAt = _now();
    final starts = await findStarts();
    final (made, last) = (_recentlyMade, _seen.lastOrNull);
    if (_buffer?.view != view || starts.isEmpty || made == null || last == null) {
      return;
    }

    final gauge = _pieces = PieceGauge(starts: starts, length: video.length);
    // How far the server was before is not known. But if it is far ahead now, it hardly was slower than the player.
    final wasAhead = made >= last.position + _room.pieces + serverLead || made >= video.length;
    final buffered = {
      if (wasAhead)
        for (final look in _seen) look.at: _gaugePieces(gauge, look, video, made: video.length),
    };
    _seen.clear();
    samples.value = [for (final sample in samples.value) sample.withBuffered(buffered[sample.at] ?? sample.buffered)];
  }

  /// Up to where the server has the video ready. Null when nobody said so for a while.
  Duration? get _recentlyMade => switch (_made) {
    (:final upTo, :final at) when _now().difference(at).abs() <= liveStatsGap => upTo,
    _ => null,
  };

  Duration? _gaugePieces(PieceGauge gauge, _Look look, FinishedVideo video, {required Duration made}) => gauge.measure(
    at: look.at,
    received: look.received,
    position: look.position,
    isStalled: look.isStalled,
    bitrate: video.bitrate,
    ahead: _room!.pieces,
    made: made,
  );

  Duration? _gaugeFinished(FinishedVideo video, int? waiting, int received, Duration position, DateTime at) {
    final (room, bitrate, isStalled) = (_room, video.bitrate, _isStalled());
    if (room == null) {
      return null;
    }
    if (!video.isWhole) {
      final look = (at: at, received: received, position: position, isStalled: isStalled);
      if ((_pieces, _recentlyMade) case (final gauge?, final made?)) {
        return _gaugePieces(gauge, look, video, made: made);
      }

      _pieces = null;
      _seen.add(look);
      if (at.difference(_seen.first.at) > liveStatsMemory) {
        _seen.removeFirst();
      }
      return null;
    }

    return bitrate == null || waiting == null
        ? null
        : _buffer!.whole.measure(
            at: at,
            received: received,
            waiting: waiting,
            position: position,
            isStalled: isStalled,
            bitrate: bitrate,
            length: video.length,
            room: room,
            speed: video.speed,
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

typedef _Look = ({DateTime at, int received, Duration position, bool isStalled});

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
