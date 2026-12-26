import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../music/music_facts.dart';
import '../observable.dart';
import '../ports.dart';
import '../preferences.dart';
import '../report.dart';
import 'anew_session.dart';
import 'connection.dart';
import 'custom_quality.dart';
import 'device_profile.dart';
import 'early_subtitles.dart';
import 'growing_list.dart';
import 'growing_session.dart';
import 'inner_subtitles.dart';
import 'line_judge.dart';
import 'next_pieces.dart';
import 'piece_session.dart';
import 'live_stats.dart';
import 'open_streams.dart';
import 'pgs_reader.dart';
import 'pgs_subtitles.dart';
import 'planner.dart';
import 'player.dart';
import 'quality.dart';
import 'quality_forecast.dart';
import 'refused_files.dart';
import 'reporter.dart';
import 'shown_ranges.dart';
import 'sound_session.dart';
import 'styled/position_clock.dart';
import 'styled/styled_subtitles.dart';
import 'subtitle_shifts.dart';
import 'subtitles.dart';
import 'title_copy.dart';
import 'track_memory.dart';
import 'video_extras.dart';

enum PlaybackPhase { loading, playing, paused, ended, failed, stopped }

enum PlaybackNotice {
  deliveryChanged,
  qualityLowered,

  /// The server does not convert to the codec of [PlaybackState.custom] as fast as that is watched, so another one comes.
  codecTooSlow,
  subtitlesFailed,
  speedRefused,
  startMissed,
}

/// What is known about a video in HDR on this screen.
enum _HdrLook {
  unknown,

  /// Without HDR so far. A screen can take a moment to change, so it is asked again before that is believed.
  doubtful,
  asMade,

  /// Without HDR, so the server converts it.
  converted,

  /// Without HDR, because the server could not convert it.
  accepted,
}

/// Whether the server repackages a file only because it has no index.
enum _IndexHelp {
  unused,
  used,

  /// What the server made of it did not play.
  failed,
}

enum PlaybackProblem { serverUnreachable, notAllowed, unplayable, noPlayer }

/// The version and tracks someone picked before starting. Null leaves it to the server.
class TrackChoice {
  const TrackChoice({this.sourceId, this.audioIndex, this.subtitleIndex, this.secondSubtitleIndex});

  final String? sourceId;
  final int? audioIndex;

  /// Negative for no subtitles.
  final int? subtitleIndex;
  final int? secondSubtitleIndex;

  bool get isAny => audioIndex != null || subtitleIndex != null;

  bool get hasTrack => [audioIndex, subtitleIndex, secondSubtitleIndex].any((index) => index != null && index >= 0);
}

class PlaybackState {
  const PlaybackState({
    this.phase = PlaybackPhase.loading,
    this.isStalled = false,
    this.item,
    this.source,
    this.audioIndex,
    this.subtitleIndex,
    this.secondSubtitleIndex,
    this.maxBitrate,
    this.isAutomatic = false,
    this.custom,
    this.speed = 1,
    this.method,
    this.copy,
    this.problem,
  });

  final PlaybackPhase phase;

  /// The picture should be moving but is not.
  final bool isStalled;
  final BaseItemDto? item;
  final MediaSourceInfo? source;
  final int? audioIndex;
  final int? subtitleIndex;

  /// Shown together with the first, for people who are learning a language.
  final int? secondSubtitleIndex;

  /// How fast the picture moves, where 1 is normal.
  final double speed;

  /// The limit someone chose, or null for the best the device can play.
  final int? maxBitrate;

  /// Whether the quality follows the line.
  final bool isAutomatic;

  /// The rest of a quality that someone put together. Whether it can be had is another matter, see
  /// [PlaybackPlanner.findCustom].
  final CustomQuality? custom;
  final PlayMethod? method;

  /// What plays from this device instead of [source] itself.
  final TitleCopy? copy;
  final PlaybackProblem? problem;

  Quality get quality => switch ((custom, maxBitrate)) {
    _ when isAutomatic => Quality.automatic,
    (final CustomQuality custom, _) => Quality.custom(custom),
    (null, final int most) => Quality.upTo(most),
    (null, null) => Quality.best,
  };

  MediaStream? get subtitleStream => subtitleStreams.where((stream) => stream.index == subtitleIndex).firstOrNull;

  Duration get duration => isLive ? Duration.zero : (source?.runTimeTicks ?? item?.runTimeTicks ?? 0).ticks;

  /// Still being made, so it has no length yet: a channel, or a recording that is running.
  bool get isGrowing => source?.isInfiniteStream ?? false;

  /// Broadcast now, and without an end. A running recording starts at its beginning and does end.
  bool get isLive => isGrowing && item?.type != BaseItemKind.recording;

  List<MediaStream> get audioStreams => source?.audioStreams ?? const [];

  List<MediaStream> get subtitleStreams => source?.subtitleStreams ?? const [];
}

/// Subtitles that come out of the file that plays, for as long as somebody listens. The [index] is that of the server.
typedef _Inner = ({int index, InnerTrack track, Stream<List<InnerPiece>> pieces});

/// Plays one item from start to stop, including everything that goes wrong.
///
/// Whoever shows the video calls [tick] about twice a second.
class Playback {
  Playback({
    required JellyfinClient client,
    required VideoPlayer player,
    required PlaybackPlanner planner,
    required PlaybackReporter reporter,
    required FileReader files,
    required Logger logger,
    PlayerTurns? turns,
    OpenStreams? streams,
    PlaylistRelay? relay,
    ShownRanges? ranges,
    RefusedFiles? refused,
    SubtitleShifts? shifts,
    Observable<SubtitleLook>? subtitleLook,
    Observable<bool>? isScreenFollowing,
    DateTime Function()? now,
  }) : _client = client,
       _player = player,
       _relay = relay,
       _ranges = ranges,
       _refused = refused,
       _shifts = shifts,
       _subtitleLook = subtitleLook,
       _isScreenFollowing = isScreenFollowing,
       _planner = planner,
       _reporter = reporter,
       _files = files,
       _logger = logger,
       _turns = turns ?? PlayerTurns(),
       _streams = streams ?? OpenStreams(),
       _now = now ?? DateTime.now {
    for (final change in <Observable<Object?>>[state, position, isSeeking]) {
      change.listen((_) => _keepTime());
    }
    subtitleLook?.listen((_) => unawaited(_changeLook()));
  }

  final JellyfinClient _client;
  final VideoPlayer _player;

  /// Whether what plays has a picture that nobody sees, see [MusicFacts.isSoundAlone].
  bool get _isSoundAlone => state.value.item?.isSoundAlone ?? false;

  /// Null on devices that cannot move around in a video that is still being made.
  final PlaylistRelay? _relay;
  final ShownRanges? _ranges;
  final RefusedFiles? _refused;
  final SubtitleShifts? _shifts;
  final Observable<SubtitleLook>? _subtitleLook;
  final Observable<bool>? _isScreenFollowing;
  final PlaybackPlanner _planner;
  final PlaybackReporter _reporter;
  final FileReader _files;
  final Logger _logger;
  final PlayerTurns _turns;
  final OpenStreams _streams;
  final DateTime Function() _now;

  late final _early = EarlySubtitles(_client, _files, logger: _logger);

  final state = Observable(const PlaybackState());
  final position = Observable(Duration.zero);

  /// How much there is so far of a video that is still being made. What is broadcast now is at its end.
  final reach = Observable(Duration.zero);
  final subtitle = Observable(const SubtitleText());

  /// Takes the place of [subtitle] for subtitles that are pictures.
  final subtitlePictures = Observable<PgsCue?>(null);

  /// How much earlier the subtitles come than their file says. Negative makes them later.
  final subtitleOffset = Observable(Duration.zero);

  /// Subtitles that are shown as the file has them. They say by themselves what is on screen at any moment.
  final styledSubtitles = Observable<StyledSubtitles?>(null);

  /// Since when somebody waits for the server to get their subtitles out of the file. Null while nobody does.
  final subtitleWait = Observable<DateTime?>(null);

  Duration get subtitlesWaited => switch (subtitleWait.value) {
    final since? => _now().difference(since),
    null => Duration.zero,
  };

  /// Knows the position more exactly than [position].
  late final clock = PositionClock(_now);
  final volume = Observable(const PlaybackVolume());

  /// Whether what is on, or comes next, waits for [play].
  final isPaused = Observable(false);

  /// The player is on its way to where someone wanted to be.
  final isSeeking = Observable(false);

  /// Whether the screen is in HDR for this video. White is then far brighter than anywhere else in the app.
  final isInHdr = Observable(false);

  FinishedVideo? get _finished {
    final PlaybackState(:method, :isGrowing, :duration, :speed) = state.value;
    final bitrate = _neededRate;
    return isGrowing || duration == Duration.zero
        ? null
        : (
            bitrate: bitrate.isFinite && bitrate > 0 ? bitrate.round() : null,
            length: duration,
            speed: speed,
            isWhole: method == PlayMethod.directPlay,
          );
  }

  /// How the video comes in, for someone who looks.
  late final liveStats = LiveStats(
    find: () => (
      videoId: state.value.item?.id,
      session: _isStarted ? _session : null,
      jumps: isSeeking.value ? null : _seeks,
      finished: _finished,
    ),
    // The state holds on to it until the picture moves again, also while the viewer pauses to let more of it load.
    isStalled: () =>
        state.value.isStalled && state.value.phase == PlaybackPhase.playing && _stoodStill >= standstillLimit,
    findStarts: () async => [for (final piece in await _findPieces(_plan)) piece.start],
    countOthers: () => _ownBytes + (_next?.received ?? 0),
    room: _planner.room,
    relay: _relay,
    now: _now,
  );
  final _notices = StreamController<PlaybackNotice>.broadcast();
  final _releases = StreamController<void>.broadcast(sync: true);

  /// The device's player is in use. It is not while the app is out of sight, even though the video is only paused.
  bool get isOpen => _isStarted;

  /// Things worth a short message while playback carries on.
  Stream<PlaybackNotice> get notices => _notices.stream;

  /// The device gives back the sound it took, from this title or from one before it. Whoever decides about playing has
  /// this one go on where that is still wanted, such as when it [isInterrupted].
  Stream<void> get releases => _releases.stream;

  /// Every open and stop takes a new number. Work that finds its number is old gives up.
  int _attempt = 0;
  PlayerSession? _session;
  StreamSubscription<PlayerEvent>? _events;
  PlaybackPlan? _plan;
  bool _isStarted = false;

  /// How the device paused it, as long as nobody has asked for anything since.
  final interruption = Observable<PlayerInterrupted?>(null);

  Delivery _delivery = Delivery.original;
  _IndexHelp _indexHelp = _IndexHelp.unused;

  /// How someone wants to have this video played. Null for whatever plays best.
  Delivery? _wanted;

  /// Whether the server is to send this title although it is on this device, see [playFromServer].
  bool _isServerWanted = false;

  /// Whether nothing came of the quality that someone put together, so that this video goes without.
  bool _isCustomGivenUp = false;

  /// When the picture stopped because the server did not get on with a codec that someone chose.
  final _serverWaits = <DateTime>{};

  /// What it last said about that.
  ({DateTime at, bool isBehind})? _serverSaid;

  /// What it came down to because the player refused everything better. Null when anything else went wrong, too.
  Delivery? _refusedTo;
  _HdrLook _look = _HdrLook.unknown;

  /// How much of the video was seen since it was opened, last moved, or last checked for HDR.
  Duration _moved = Duration.zero;

  /// Versions the server could not convert, so that nobody waits for that again.
  final _keptPale = <String?>{};
  Duration _openedAt = Duration.zero;
  DateTime? _startedAt;
  Duration? _seekTarget;
  DateTime? _soughtAt;

  /// Counts seeks, so that a position read before one is not taken for the one after.
  int _seeks = 0;

  /// The last jump, until the picture moves there: where to, when it was, how long the picture had moved before, and
  /// what had come in by then.
  ({Duration to, DateTime at, Duration watched, Future<Arrival> arrival})? _jump;

  /// When the picture was seen standing still since it last moved, and what had come in by then.
  final _standstill = <({DateTime at, Future<Arrival> arrival})>[];

  /// When the picture went on after the line had been too slow for it, for as long as the quality stays as it is.
  final _droughts = <DateTime>[];

  /// Where someone wanted to go back to. Null after a jump ahead, which may land a little later.
  Duration? _backTo;

  /// See [_findStart]. Those of one stream.
  ({Uri uri, Future<WholeList?> list})? _list;

  /// The player says that it is far from where it should be. Only the second time in a row counts, because it may say
  /// so for a moment while it loads.
  bool _isAstray = false;

  /// See [catchUp].
  bool _isCatchingUp = false;
  bool _isTicking = false;
  DateTime? _movedAt;

  /// When the player last said where it is, or got to where it was sent. Before that the picture may have stood still.
  DateTime? _seenAt;

  /// How long the picture has moved since the player was opened, wherever that was in the video.
  Duration _watched = Duration.zero;

  /// How many times in a row a channel did not open.
  int _refusals = 0;
  DateTime? _reportedAt;

  /// Whether someone chose tracks that the server has not heard of yet in a way that makes it keep them.
  bool _isChoiceUntold = false;
  Subtitles? _subtitles;
  Subtitles? _secondSubtitles;
  PictureSubtitles? _pgs;

  /// Those that come out of the file as it plays, and whether the server was asked for all of them at once as well.
  final _inner = <int, StreamSubscription<List<InnerPiece>>>{};
  StyledSubtitles? _innerStyled;
  bool _isWholeAsked = false;

  /// One that turned out not to hand out what it had listed.
  PlayerSession? _silent;

  /// Those last shown as the file has them, in case they come on again, and which ones of a video they are.
  ({MediaSourceInfo source, int index, StyledSubtitles subtitles})? _keptStyled;

  /// Whether the file of those that are on is more than a TV can hold. Their words alone are no smaller.
  bool _areSubtitlesTooLarge = false;

  /// Whether the server draws in the subtitles that are on although the app could. See [drawInSubtitles].
  bool _areSubtitlesDrawnIn = false;
  Timer? _subtitleTurn;

  /// Goes up whenever other subtitles are to be shown, or the same ones in another look. What was asked for before that
  /// comes too late.
  int _subtitleChanges = 0;

  /// The position whose subtitles are on screen.
  Duration _shownAt = Duration.zero;

  /// What the player was last told, which starts at the normal speed.
  double _sessionSpeed = 1;

  /// Whether the speed was last chosen for an audiobook.
  bool _isSpeedForBook = false;
  PlayerFailed? _earlyFailure;

  /// Where the video last ended too early.
  Duration? _cutAt;

  /// Every [expect] takes a new number.
  int _expectation = 0;

  String? _entryId;

  /// See [PlaybackSnapshot.marks].
  UserItemDataDto? _marks;
  double _loudness = 1;

  /// Since when nobody may see the picture that is open, and what the line may carry for the sound alone. See [turnInto].
  ({DateTime at, Future<BitrateLimit> Function() findLimit})? _unseen;

  /// Whether the player was opened for the sound alone, so that it has no picture to show.
  bool _isOpenForSound = false;

  /// What the line can carry, as far as anyone knows.
  int? _measuredBitrate;

  /// Finds out the limit for something that was to play from this device, or that was opened along another line. Null once
  /// that is known.
  Future<BitrateLimit> Function()? _findLimit;

  /// Whether what plays was opened along a line that is not the one of this device any more. It may still come in for a
  /// while.
  bool _isLineOld = false;

  /// The limit we set ourselves, because the connection could not keep up or, where that decides, could carry more.
  int? _foundBitrate;
  bool _canLowerQuality = true;

  /// How far the quality may go up by itself. Null where it does not follow the line.
  int? _automaticBitrate;
  LineJudge? _judge;
  bool _isChangingQuality = false;

  /// How long it took the last time until the first piece of another quality was made, with all that was asked for it. Null
  /// until there was one.
  Duration? _changeTook;

  /// The first pieces of another quality: while they come in, and for as long as the player may still read them. Then how
  /// much came in for all those before them, and whoever waits for the moment to go over.
  NextPieces? _next;
  int _ownBytes = 0;
  ({bool isLess, Completer<void> isDone})? _change;

  /// Those that the player can go over to by itself, by their bits per second, and what the server has said about them. Null
  /// where it has to be opened again for another one.
  Map<int, PlaybackPlan?>? _qualities;

  /// The quality it went over from. The server is told a little later that nobody needs it any more.
  ({PlaybackPlan plan, DateTime at})? _left;

  /// What the line has shown to carry, while the quality follows it.
  final lineSpeed = Observable<LineSpeed?>(null);

  /// How often the decoder of the device has given up on this video, and what it was given until the server converted it
  /// for that reason.
  int _decoderLosses = 0;
  Delivery? _givenToDecoder;

  /// How long the picture may stand still, which grows with every try that changes nothing.
  Duration _patience = stallLimit;

  /// [item] must include its media sources. [measuredBitrate] is the limit where nobody chose one, and [automaticBitrate]
  /// see [BitrateLimit.automatic]. For a title that is on this device there is [findLimit] instead, which is only asked
  /// when the server has to help after all. With [areTracksChosen], someone picked [tracks] by hand.
  Future<void> start(
    BaseItemDto item, {
    Duration from = Duration.zero,
    TrackChoice tracks = const TrackChoice(),
    int? maxBitrate,
    int? measuredBitrate,
    int? automaticBitrate,
    CustomQuality? custom,
    Future<BitrateLimit> Function()? findLimit,
    String? entryId,
    bool areTracksChosen = false,
  }) async {
    final attempt = ++_attempt;
    // Closed first, so that the last report still describes the previous item.
    await _close();
    if (attempt != _attempt) {
      return;
    }

    unawaited(_reporter.end());
    final chosen = _findSource(item, tracks);
    _look = _HdrLook.unknown;
    _wanted = null;
    _isServerWanted = false;
    _automaticBitrate = automaticBitrate;
    _measuredBitrate = measuredBitrate;
    _findLimit = findLimit;
    _unseen = null;
    _cutAt = null;
    _entryId = entryId;
    _isChoiceUntold = areTracksChosen;
    // The versions of a film share some of it, and only that of one is known.
    _marks = item.mediaSources.length > 1 ? null : item.userData;
    position.value = reach.value = from;
    subtitleOffset.value = Duration.zero;
    _areSubtitlesDrawnIn = false;
    _dropStyled();
    final speed = _getSpeedFor(item);
    if (chosen == null) {
      _beginAtBest(item, chosen);
      state.value = PlaybackState(
        phase: PlaybackPhase.failed,
        item: item,
        problem: PlaybackProblem.unplayable,
        speed: speed,
      );
      return;
    }

    state.value = _mapStart(item, chosen, tracks, maxBitrate: maxBitrate, custom: custom, speed: speed);
    _beginAtBest(item, chosen);
    _recallShift();
    await _open(notice: isCodecSkipped ? PlaybackNotice.codecTooSlow : null);
  }

  /// Asks the server now what [start] will ask it. Only about files, because anything else the server may open just to
  /// have a look at it, such as a stream from elsewhere or a tuner.
  void askBeforehand(
    BaseItemDto item, {
    TrackChoice tracks = const TrackChoice(),
    int? maxBitrate,
    int? measuredBitrate,
    CustomQuality? custom,
  }) {
    final source = _findSource(item, tracks);
    if (source == null || ![source, ...item.mediaSources].every(_isVideoFile)) {
      return;
    }

    _planner.askBeforehand(
      _mapExpected(item, source, tracks, maxBitrate: maxBitrate, measuredBitrate: measuredBitrate, custom: custom),
    );
  }

  PlaybackRequest _mapExpected(
    BaseItemDto item,
    MediaSourceInfo source,
    TrackChoice tracks, {
    int? maxBitrate,
    int? measuredBitrate,
    CustomQuality? custom,
  }) {
    final most = maxBitrate ?? measuredBitrate ?? qualitySteps.first;
    final found = item.isSoundAlone ? null : _planner.findCustom(custom, source);
    final isMadeAnew =
        found != null && !_planner.isHere(item.id!, version: source) && !found.isMetBy(source, mostNow: most);
    return _mapRequest(
      _mapStart(item, source, tracks, maxBitrate: maxBitrate),
      maxBitrate: most,
      delivery: _findDelivery(item, source, look: _expectLook(source), isMadeAnew: isMadeAnew),
      custom: found,
    );
  }

  /// Whether one song can go over into the next. See [expect].
  bool get isGapless => _planner.isGapless;

  /// Has the player ready for the song that will [start] when this one is over. Null takes that back. [loudness] is that
  /// of [setLoudness].
  Future<void> expect(
    BaseItemDto? song, {
    TrackChoice tracks = const TrackChoice(),
    int? maxBitrate,
    int? measuredBitrate,
    double loudness = 1,
  }) async {
    final attempt = _attempt;
    final expectation = ++_expectation;
    final source = song == null ? null : _findSource(song, tracks);
    final uri = source == null || !_isFile(source)
        ? null
        : await _planner.foresee(
            _mapExpected(song!, source, tracks, maxBitrate: maxBitrate, measuredBitrate: measuredBitrate),
          );
    if (attempt == _attempt && expectation == _expectation) {
      _player.expect(uri == null ? null : (uri: uri, volume: volume.value.factor * loudness));
    }
  }

  bool _isVideoFile(MediaSourceInfo source) => _isFile(source) && source.videoStream != null;

  bool _isFile(MediaSourceInfo source) =>
      source.protocol == MediaProtocol.file &&
      !(source.isRemote ?? false) &&
      !(source.requiresOpening ?? false) &&
      !(source.isInfiniteStream ?? false);

  MediaSourceInfo? _findSource(BaseItemDto item, TrackChoice tracks) =>
      item.mediaSources.where((source) => source.id == tracks.sourceId).firstOrNull ??
      findOwnVersion(item) ??
      (_isBroadcast(item) ? MediaSourceInfo.of(isInfiniteStream: true) : null);

  PlaybackState _mapStart(
    BaseItemDto item,
    MediaSourceInfo source,
    TrackChoice tracks, {
    required int? maxBitrate,
    CustomQuality? custom,
    double speed = 1,
  }) => PlaybackState(
    item: item,
    source: source,
    audioIndex: tracks.audioIndex ?? source.defaultAudioStreamIndex,
    subtitleIndex: _mapSubtitle(tracks.subtitleIndex ?? source.defaultSubtitleStreamIndex),
    secondSubtitleIndex: _mapSubtitle(tracks.secondSubtitleIndex),
    maxBitrate: maxBitrate,
    isAutomatic: _automaticBitrate != null,
    custom: custom,
    speed: speed,
  );

  void _beginAtBest(BaseItemDto? item, MediaSourceInfo? source, {bool isCustomGivenUp = false}) {
    _forgetLine();
    _isCustomGivenUp = isCustomGivenUp;
    _delivery = _firstDelivery(item, source);
    _indexHelp = _IndexHelp.unused;
    _refusals = 0;
    _refusedTo = null;
    _decoderLosses = 0;
    _givenToDecoder = null;
  }

  /// What one line could not carry says nothing about another, and nothing about another title.
  void _forgetLine() {
    _foundBitrate = null;
    _canLowerQuality = true;
    _patience = stallLimit;
    _droughts.clear();
    _serverWaits.clear();
    _serverSaid = null;
    _judge = _newJudge();
  }

  LineJudge? _newJudge() => _automaticBitrate == null ? null : LineJudge(most: _automaticBitrate!, now: _now);

  bool _isBroadcast(BaseItemDto item) => item.type == BaseItemKind.tvChannel || item.type == BaseItemKind.recording;

  Delivery _firstDelivery(BaseItemDto? item, MediaSourceInfo? source) {
    if (item?.isSoundAlone ?? false) {
      // How the picture looks best is nobody's question then.
      return Delivery.original;
    }

    if (_wanted case final Delivery wanted) {
      return wanted;
    }

    if (_look == _HdrLook.unknown) {
      _look = _expectLook(source);
    }
    return _findDelivery(item, source, look: _look, isMadeAnew: _isMadeAnew);
  }

  /// What the picture is to be, as far as that can be had. Someone who chose how this video is played wants just that.
  CustomQuality? get _custom {
    final PlaybackState(:custom, :source) = state.value;
    final isOther = _wanted == Delivery.original || _wanted == Delivery.repackaged;
    return _isCustomGivenUp || _isSoundAlone || isOther ? null : _planner.findCustom(custom, source);
  }

  /// Whether the picture is not what someone wants it to be, so that the server has to make one that is. What is on this
  /// device plays from there, whatever it is like.
  bool get _isMadeAnew {
    final PlaybackState(:item, :source) = state.value;
    final isFromHere = !_isServerWanted && item != null && _planner.isHere(item.id!, version: source);
    return !isFromHere && source != null && !(_custom?.isMetBy(source, mostNow: _bitrateLimit) ?? true);
  }

  /// Whether someone chose a codec that was too slow for the server the last time.
  bool get isCodecSkipped {
    final PlaybackState(:custom, :source) = state.value;
    final codec = custom?.codec;
    return codec != null &&
        _custom != null &&
        !custom!.isMetBy(source!) &&
        _planner.slowCodecs.isTooSlow(codec, source, custom: custom);
  }

  /// What is known before the video was ever on.
  _HdrLook _expectLook(MediaSourceInfo? source) => switch (_ranges?.isPale(source) ?? false) {
    false => _HdrLook.unknown,
    true => _keptPale.contains(source?.id) ? _HdrLook.accepted : _HdrLook.converted,
  };

  /// The broadcast itself cannot be paused. Repackaged, the server keeps what was sent since tuning in.
  Delivery _findDelivery(
    BaseItemDto? item,
    MediaSourceInfo? source, {
    required _HdrLook look,
    required bool isMadeAnew,
  }) => switch (item?.type) {
    _ when look == _HdrLook.converted || isMadeAnew => Delivery.converted,
    BaseItemKind.tvChannel => Delivery.repackaged,
    // What is known of the file itself says nothing about a copy that was made of it.
    _ when _hasCopy(item, source) => Delivery.original,
    _ => _refused?.find(source) ?? Delivery.original,
  };

  bool _hasCopy(BaseItemDto? item, MediaSourceInfo? source) =>
      item != null && source != null && _planner.findCopy(item.id!, source) != null;

  Future<void> play() async {
    final wasInterrupted = isInterrupted;
    interruption.value = null;
    isPaused.value = false;
    if (state.value.phase != PlaybackPhase.paused) {
      if (wasInterrupted) {
        // While it still opens, nobody else asks the device again.
        await _command((session) => session.play());
      }
      return;
    }

    if (_session == null) {
      return _open();
    }

    _movedAt = _seenAt = _now();
    _set(phase: PlaybackPhase.playing);
    _showSubtitle();
    await _command((session) => session.play());
    await _applySpeed();
    _reportProgress();
  }

  Future<void> pause() async {
    final wasInterrupted = isInterrupted;
    interruption.value = null;
    _isCatchingUp = false;
    isPaused.value = true;
    if (state.value.phase != PlaybackPhase.playing) {
      if (wasInterrupted) {
        // Else the player would go on by itself once the device lets it.
        await _command((session) => session.pause());
      }
      if (_session == null && isGapless) {
        // The next song may be heard already, long before the server has said enough to open it.
        _player.expect(null);
      }
      return;
    }

    _showPaused();
    await _command((session) => session.pause());
    _reportProgress();
  }

  void _showPaused() {
    _set(phase: PlaybackPhase.paused);
    _subtitleTurn?.cancel();
  }

  Future<void> togglePause() => isPaused.value ? play() : pause();

  /// Whether the device paused it, and nobody has asked for anything since.
  bool get isInterrupted => interruption.value != null;

  /// Whether it did so only for a while. See [PlayerInterrupted.isBrief].
  bool get isBrieflyInterrupted => interruption.value?.isBrief ?? false;

  bool get _isPauseWanted => isPaused.value && !isInterrupted;

  Future<void> seekBy(Duration offset) => seekTo(position.value + offset);

  /// Whether there is still more coming of a video that was being made when it was opened.
  bool get isComingIn => switch (_session) {
    final GrowingSession session => !session.isComplete,
    _ => state.value.isGrowing,
  };

  /// How long ago the picture on screen was broadcast.
  Duration get behind {
    final behind = reach.value - position.value;
    return behind.isNegative || !isComingIn ? Duration.zero : behind;
  }

  /// Whether there is nothing newer worth going to. A film is never live.
  bool get isAtLive => isComingIn && behind <= liveLag;

  /// Whether to offer the way to live. Someone who is on it already needs no other.
  bool get isBehind => behind > liveLag && !_isCatchingUp;

  /// False only for broadcasts on devices that cannot keep up with one.
  bool get canSeek => !state.value.isGrowing || _relay != null;

  /// Goes to the newest there is. Of a recording that was only just opened, the server is still handing over what
  /// it recorded before. There this goes on to the end once all of that is there.
  Future<void> catchUp() {
    final seek = seekTo(reach.value);
    _isCatchingUp = true;
    return seek;
  }

  /// Where a jump to [target] ends up. A player needs some of the video ahead of it, so in one that is still coming in
  /// a jump gets only close to the end. Someone who is closer to it stays there.
  Duration landingFor(Duration target) {
    if (target < Duration.zero) {
      return Duration.zero;
    }

    final PlaybackState(:isGrowing, :isLive, :duration) = state.value;
    final known = switch (_session) {
      final GrowingSession session => session.farthest,
      _ => null,
    };
    final last = known ?? (isGrowing ? reach.value : duration);
    final isKnown = known != null || isLive || last > Duration.zero;
    if (!isKnown || target <= last) {
      return target;
    }

    final isCloser = isGrowing && target > position.value && position.value > last;
    return isCloser ? position.value : last;
  }

  /// Moves at once on screen. Quick repeated seeks end at the last one.
  ///
  /// Not every place can be reached exactly. Going back ends a little before [target], unless whoever asks
  /// [canEndLater] because they can wait there.
  Future<void> seekTo(Duration target, {bool canEndLater = false}) async {
    _isCatchingUp = false;
    if (!canSeek) {
      return;
    }

    final landing = landingFor(target);
    if (state.value.isGrowing && target > landing && landing == position.value) {
      return;
    }

    _backTo = landing < position.value && !canEndLater ? landing : null;
    position.value = landing;
    _moved = Duration.zero;
    _showSubtitle();
    if (_isStarted) {
      final isLiveFound = switch (_session) {
        GrowingSession(:final findsLive) => findsLive,
        _ => false,
      };
      await _jumpTo(isLiveFound ? target : landing);
    }
  }

  Future<void> _jumpTo(Duration target) async {
    _seeks++;
    _seekTarget = target;
    _soughtAt = _now();
    if (isSeeking.value) {
      if (_session case final GrowingSession session) {
        session.giveUpJump();
      }
      return;
    }

    if (_isHelpWanted && (_watched < knownAfter || _isOneOf(containersReadInOrder))) {
      return _openIndexed();
    }

    final session = _session;
    isSeeking.value = true;
    _movedAt = _now();
    while (session == _session && _seekTarget != null) {
      if (session is GrowingSession && !session.canPlayerSeek) {
        await _rest();
      }
      final wanted = _seekTarget;
      if (session != _session || wanted == null) {
        break;
      }

      final next = _backTo == null ? wanted : await _findStart(wanted);
      if (session != _session || _seekTarget != wanted) {
        continue;
      }

      if (position.value == wanted) {
        position.value = next;
      }
      _seekTarget = null;
      final begun = _movedAt = _now();
      _noteJump(session!, to: next);
      final hasArrived = await _command((session) => session.seek(next));
      if (session != _session) {
        return;
      }

      _logger.debug('Seek to $next took ${_now().difference(begun).inMilliseconds} ms');
      // On its way there the picture could not move.
      _movedAt = _seenAt = _now();
      if (!hasArrived && _seekTarget == null) {
        if (_canRepackage) {
          return _repackage('refuses to go to $next');
        }

        await locate();
      } else if (session is GrowingSession && _seekTarget == null) {
        // Less may have come than was due, and then it went less far.
        position.value = session.position;
      }
    }
    if (session != _session) {
      return;
    }

    isSeeking.value = false;
    _showSubtitle();
    _reportProgress();
  }

  void _noteJump(PlayerSession session, {required Duration to}) {
    _isAstray = false;
    _jump = (to: to, at: _now(), watched: _watched, arrival: session.getArrival());
  }

  /// Whether the server could hand out the video another way. Where it cannot copy the picture it converts it, which is
  /// still better than a jump that leads nowhere.
  bool get _canRepackage =>
      _plan?.method == PlayMethod.directPlay &&
      !_plan!.isHere &&
      !state.value.isGrowing &&
      (_plan?.source.supportsTranscoding ?? true);

  /// Whether a jump in this file is as slow the next time, and the server can help with the picture as it is. One slow
  /// jump is not worth converting the rest of the video for.
  bool get _isBetterRepackaged =>
      _indexHelp != _IndexHelp.failed &&
      _canRepackage &&
      _planner.canCopyPicture(_plan!.source) &&
      _isOneOf(containersWithoutIndex);

  /// The same before the player got lost in the file. Someone who chose the file itself gets to see how that goes.
  bool get _isHelpWanted => _wanted == null && _isBetterRepackaged;

  /// Whether the player would first have to find a place in the middle of such a file. It cannot be stopped on its way:
  /// it goes on loading, and the next one waits for it. Where the file was over too early the server has no more of it.
  bool get _isFarIn => position.value > Duration.zero && position.value != _cutAt && _isHelpWanted;

  /// Has the server repackage a file that plays well, only because it has no index.
  Future<void> _openIndexed({PlaybackNotice? notice}) {
    _indexHelp = _IndexHelp.used;
    _delivery = Delivery.repackaged;
    return _open(notice: notice);
  }

  /// What is tried next. Of a file that plays after all, the server's version has failed before.
  Delivery? get _nextDelivery =>
      _indexHelp == _IndexHelp.failed && _delivery == Delivery.original ? Delivery.converted : _delivery.next;

  /// Goes back to the file when what the server made of it does not play.
  bool _dropIndexHelp() {
    if (_indexHelp != _IndexHelp.used || _delivery != Delivery.repackaged) {
      return false;
    }

    _indexHelp = _IndexHelp.failed;
    _delivery = Delivery.original;
    return true;
  }

  bool _isOneOf(Set<String> containers) => _plan?.source.container?.split(',').any(containers.contains) ?? false;

  static const _isLost = 'takes too long to find its way';

  /// In some files a player does not find its way. In what the server makes of them it does. When the server is at
  /// another address by now, the file is not to blame.
  Future<void> _repackage(String reason) async {
    final attempt = _attempt;
    await _client.route.confirm();
    if (attempt != _attempt) {
      return;
    }

    if (_isServerElsewhere) {
      return _open();
    }

    _logger.debug('The player $reason, so the server repackages the video');
    _delivery = _nextDelivery!;
    await _open(notice: PlaybackNotice.deliveryChanged);
  }

  /// Whether the player is where nobody sent it. Where the server makes the video, a jump may end elsewhere.
  bool _isFarOff(Duration current) {
    final isBefore = current < position.value - strayLimit;
    final isAfter = current > position.value + _played + strayLimit;
    return _jump == null ? isBefore && !state.value.isGrowing : (isBefore || isAfter) && _canRepackage;
  }

  /// How far the picture can have come since it was last seen.
  Duration get _played => _now().difference(_seenAt!) * pace;

  /// Whether a jump back ended at the next place where a picture can start, instead of the one before. In some videos
  /// those are ten seconds apart, and going back by ten again and again would lead nowhere. Whoever got a list for the jump
  /// began where that does.
  bool _isLate(Duration current) {
    final backTo = switch (_session) {
      PieceSession(hasMoved: false) => null,
      _ => _backTo,
    };
    final isNew = _jump != null && _jump!.to > Duration.zero;
    return backTo != null && isNew && !state.value.isGrowing && current > backTo + _played + lateLimit;
  }

  /// Asks for a place further back by as much as the player went too far.
  Future<void> _goFurtherBack(Duration current) {
    final asked = _jump!.to;
    final late = current - asked;
    final next = asked - (late > furtherBack ? late : furtherBack);
    return _jumpTo(next > Duration.zero ? next : Duration.zero);
  }

  /// Where [_goFurtherBack] sent the player last, unless someone wants to be elsewhere by now.
  Duration? get _furtherBack => _backTo != null && _seekTarget == null ? _jump?.to : null;

  /// Where to send a player that has to show [target]. A stream comes in pieces, and players begin with the next piece
  /// instead of the one that [target] is in. Sound can begin anywhere.
  Future<Duration> _findStart(Duration target) async {
    if (target == Duration.zero || _isSoundAlone || state.value.source?.videoStream == null) {
      return target;
    }

    final list = await _findList(_plan).timeout(pieceListLimit, onTimeout: () => null);
    return list?.pieceAt(target)?.start ?? target;
  }

  /// The pieces that the server makes of a finished video. None for a file, or when nobody knows.
  Future<List<VideoPiece>> _findPieces(PlaybackPlan? plan) async => (await _findList(plan))?.pieces ?? const [];

  Future<WholeList?> _findList(PlaybackPlan? plan) async {
    final relay = _relay;
    if (plan == null ||
        relay == null ||
        plan.method == PlayMethod.directPlay ||
        plan.isOneWay ||
        state.value.isGrowing) {
      return null;
    }

    final known = _list;
    final found = known?.uri == plan.uri ? known! : (uri: plan.uri, list: _readList(relay, plan.uri, known?.list));
    _list = found;
    return found.list;
  }

  /// The one [before] was of the same video.
  Future<WholeList?> _readList(PlaylistRelay relay, Uri uri, Future<WholeList?>? before) async {
    try {
      // Both have the same pieces only where the server makes a picture of its own for each.
      final other = _qualities == null ? null : await before;
      if (other?.findOther(of: skipVersions(uri, hasLength: true)) case final WholeList list) {
        return list;
      }

      final list = await askForPieceList(uri, relay: relay);
      final text = await relay.read(list);
      _ownBytes += text.length;
      return WholeList(text, of: list);
    } on Exception catch (error) {
      _logger.debug('Where the pieces begin is not known: $error');
      // The line may only be gone for a moment.
      _list = null;
      return null;
    }
  }

  /// Whether a picture that stands still since a jump would move if it was up to the line.
  Future<bool> _isStuckAfterJump(PlayerSession session) async {
    final jump = _jump;
    if (jump == null || !_canRepackage) {
      return false;
    }

    final rate = await _measureLine(session, since: jump.at, before: jump.arrival);
    return rate != null && (rate <= restingRate || rate >= _neededRate);
  }

  /// Whether the player only waits for more of the video, and still gets it, but more slowly than it is watched. What is
  /// still being made never comes in faster, so there that says nothing.
  Future<bool> _isStarved(PlayerSession session) async {
    if (state.value.isGrowing) {
      return false;
    }

    final first = _standstill.first;
    final recent = _standstill.lastWhere((look) => _now().difference(look.at) >= arrivalGapLimit, orElse: () => first);
    final rate = await _measureLine(session, since: first.at, before: first.arrival);
    final recentRate = await _measureLine(session, since: recent.at, before: recent.arrival);
    return rate != null && rate < _neededRate * lineOverhead && recentRate != null && recentRate > restingRate;
  }

  /// Whether the line is too slow for the video, and did not just have a gap: something came in with every second of
  /// [droughtLimit], and it was not enough. How much a scene needs at this speed does not matter then. After a jump
  /// the picture always waits.
  Future<bool> _isDrought() async {
    final now = _now();
    final looks = _standstill.where((look) => now.difference(look.at) <= droughtLimit).toList();
    final isShort = now.difference(_movedAt!) < droughtLimit;
    if (isShort || looks.isEmpty || _jump != null || state.value.isGrowing) {
      return false;
    }

    var last = looks.first;
    for (final look in looks) {
      final time = look.at.difference(last.at);
      if (time < droughtStep) {
        continue;
      }

      final rate = _findRate(await last.arrival, await look.arrival, time);
      if (rate == null || rate <= restingRate) {
        return false;
      }
      last = look;
    }
    return last != looks.first;
  }

  /// Remembers that the picture stood still until now because the line is too slow.
  Future<void> _noteDrought(PlayerSession session) async {
    _standstill.removeWhere((look) => !look.at.isAfter(_movedAt!));
    if (await _isDrought() && session == _session) {
      _droughts.add(_now());
    }
  }

  /// Whether the quality is what stops the picture, where it follows the line. A gap says nothing about how much that
  /// carries, so something has to come in all the time without being enough, or for [isLong].
  Future<bool> _isTooMuch(PlayerSession session, {required bool isLong}) async =>
      await _isDrought() || (isLong && await _isStarved(session));

  /// How many bits a second came in since then. Null when the device does not say.
  Future<double?> _measureLine(
    PlayerSession session, {
    required DateTime since,
    required Future<Arrival> before,
  }) async => _findRate(await before, await session.getArrival(), _now().difference(since));

  double? _findRate(Arrival before, Arrival after, Duration time) => switch ((before.received, after.received)) {
    (final before?, final after?) => (after - before) * 8000 / max(1, time.inMilliseconds),
    _ => null,
  };

  /// How many bits a second the video has. What the server converts has no more than it was asked for.
  num get _neededRate {
    if (_isSoundAlone) {
      return min(soundAloneBitrate, _bitrateLimit);
    }

    final bitrate = state.value.source?.bitrate ?? double.infinity;
    return _plan?.method == PlayMethod.directPlay ? bitrate : min(bitrate, _bitrateLimit);
  }

  /// Each jump opens the player again there, so only the last of several is worth it.
  Future<void> _rest() async {
    for (var left = growingSeekRest; left > Duration.zero; left = growingSeekRest - _now().difference(_soughtAt!)) {
      await Future<void>.delayed(left);
    }
  }

  /// Asks the player where it really is, unless the viewer has moved on by the time it answers.
  Future<void> locate() async {
    final seeks = _seeks;
    await _command((session) async {
      final real = await session.getPosition();
      if (session == _session && seeks == _seeks) {
        position.value = real;
        _showSubtitle();
      }
    });
  }

  Future<void> selectAudio(int index) async {
    if (index == state.value.audioIndex) {
      return;
    }

    _set(audioIndex: index);
    _tellChoice();
    if (_isStarted && _hasAllTracks && _canPickSound(index)) {
      final session = _session!;
      final isPicked = await _pickAudioTrack(session);
      if (session != _session) {
        return;
      }

      if (isPicked) {
        return;
      }

      _delivery = Delivery.repackaged;
    }
    await _open();
  }

  /// Whether what plays is the file itself, and not something that was made of it.
  bool get _hasAllTracks => _plan?.method == PlayMethod.directPlay && _plan!.copy == null;

  /// The server let the file through for the track that was on, and not for all the others in it.
  bool _canPickSound(int index) =>
      state.value.audioStreams.any((stream) => stream.index == index && _planner.isPlayedAsIs(stream));

  /// Null turns subtitles off, and the second ones with them.
  Future<void> selectSubtitle(int? index) async {
    if (index == state.value.subtitleIndex) {
      return;
    }

    final wasDrawnIn = _isDrawnIn(state.value.subtitleIndex);
    _keepShift();
    _areSubtitlesDrawnIn = false;
    final canKeepSecond = index != state.value.secondSubtitleIndex && _isText(index);
    _set(subtitleIndex: () => index, secondSubtitleIndex: canKeepSecond ? null : () => null);
    _recallShift();
    _tellChoice();
    if (wasDrawnIn || _isDrawnIn(index)) {
      return _open();
    }

    await _loadSubtitles();
  }

  /// Only subtitles that the app writes can be shown together.
  Future<void> selectSecondSubtitle(int? index) async {
    final isPair = _isText(state.value.subtitleIndex) && _isText(index);
    if (index == state.value.secondSubtitleIndex || (index != null && !isPair)) {
      return;
    }

    _set(secondSubtitleIndex: () => index);
    await _loadSubtitles();
  }

  /// Whether a second subtitle can be shown with this one.
  bool canPair(MediaStream subtitle) => !isPgs(subtitle) && !_planner.isDrawnIn(subtitle);

  bool get canShiftSubtitles => state.value.subtitleStream != null && !_isDrawnIn(state.value.subtitleIndex);

  /// Whether someone waits for pictures that the server is still getting out of the file, or cannot get at all. Or for
  /// subtitles that only the server can hold.
  bool get canDrawInSubtitles =>
      canShiftSubtitles && (_areSubtitlesTooLarge || (_pgs == null && isPgs(state.value.subtitleStream!)));

  /// Whether the subtitles that are on have a look of their own, which the app can show.
  bool get areSubtitlesStyled => canShiftSubtitles && isStyled(state.value.subtitleStream!);

  /// Has the server draw the subtitles that are on into the picture, which it can do at once. It converts the video for
  /// that. This holds until other ones are chosen.
  Future<void> drawInSubtitles() {
    _areSubtitlesDrawnIn = true;
    return _open();
  }

  /// See [PlaybackPlanner.findVersion].
  MediaSourceInfo? findVersion(BaseItemDto item) => _planner.findVersion(item);

  /// See [PlaybackPlanner.describeHere].
  BaseItemDto describeHere(BaseItemDto item) => _planner.describeHere(item);

  /// See [PlaybackPlanner.findCopy].
  int? findCopiedSound(BaseItemDto item, MediaSourceInfo version) => _planner.findCopy(item.id!, version)?.audioIndex;

  /// See [PlaybackPlanner.isHere].
  bool isHere(String itemId) => _planner.isHere(itemId);

  /// See [PlaybackPlanner.findSound].
  int? findSound(MediaSourceInfo version, {int? wished}) => _planner.findSound(version, wished: wished);

  /// Whether this track is more work for the server: sound it has to convert, or subtitles it draws into the picture.
  bool isConverted(MediaStream track) =>
      track.type == MediaStreamType.subtitle ? _planner.isDrawnIn(track) : !_planner.isPlayedAsIs(track);

  void setSubtitleOffset(Duration offset) {
    subtitleOffset.value = offset;
    _showSubtitle();
    if (offset != Duration.zero) {
      unawaited(_replaceInner());
    }
  }

  /// Not with every step, because a held key takes many.
  void _keepShift() {
    final PlaybackState(:source, :subtitleStream) = state.value;
    if (source != null) {
      _shifts?.keep(source, subtitleStream, subtitleOffset.value);
    }
  }

  void _recallShift() {
    final PlaybackState(:source, :subtitleStream) = state.value;
    subtitleOffset.value = _shifts?.find(source!, subtitleStream) ?? Duration.zero;
  }

  double _getSpeedFor(BaseItemDto item) {
    final isBook = item.type == BaseItemKind.audioBook;
    if (item.isSong || isBook == _isSpeedForBook) {
      return state.value.speed;
    }

    _isSpeedForBook = isBook;
    return 1;
  }

  /// Stays for the videos after this one, also past music in between. An audiobook hands it on to audiobooks only.
  Future<void> setSpeed(double speed) async {
    _set(speed: speed);
    if (_isStarted && !isPaused.value) {
      await _applySpeed();
    }
  }

  /// Takes over what the server has learnt about the item meanwhile, without disturbing the picture.
  void updateItem(BaseItemDto item) {
    final old = state.value;
    final source = item.mediaSources.where((source) => source.id == old.source?.id).firstOrNull;
    if (item.id != old.item?.id || source == null) {
      return;
    }

    int? find(int? index) => findRenumbered(index, before: old.source!, after: source);
    _set(
      item: item,
      source: source,
      audioIndex: find(old.audioIndex),
      subtitleIndex: () => find(old.subtitleIndex),
      secondSubtitleIndex: () => find(old.secondSubtitleIndex),
    );
  }

  /// How a picture that is not as wide as the screen is shown, now and in the videos that follow.
  void setPictureShape(PictureShape shape) => _player.setPictureShape(shape);

  /// Whoever plays one thing after another says that this was the last.
  void rest() => _player.rest();

  /// How someone chose to have this video played. Null when nobody did, and when it does not play that way.
  Delivery? get chosenDelivery {
    // The file itself cannot get smaller.
    final isTooMuch = _wanted == Delivery.original && _foundBitrate != null;
    return _delivery == _wanted && !isTooMuch ? _wanted : null;
  }

  /// Has this video played in one way from the same place, or in whatever way is best. Where that fails, it goes on as
  /// always.
  Future<void> selectDelivery(Delivery? delivery) {
    _wanted = delivery;
    // Nothing can be drawn into the original.
    _areSubtitlesDrawnIn = _areSubtitlesDrawnIn && delivery != Delivery.original;
    // Whoever chooses for themselves gets the colours that come with it.
    _look = delivery == null ? _HdrLook.unknown : _HdrLook.accepted;
    _beginAtBest(state.value.item, state.value.source);
    return _open();
  }

  /// Null plays the best the device can, or else what [measuredBitrate] and [automaticBitrate] say. See [start].
  Future<void> setMaxBitrate(int? maxBitrate, {int? measuredBitrate, int? automaticBitrate, CustomQuality? custom}) {
    _setLimit((chosen: maxBitrate, measured: measuredBitrate, automatic: automaticBitrate, custom: custom));
    // The file has the quality it has, and a picture of one's own is no other.
    _wanted = _wanted == Delivery.original || custom != null ? null : _wanted;
    if (_look == _HdrLook.asMade) {
      _look = _HdrLook.unknown;
    }
    _beginAtBest(state.value.item, state.value.source);
    return _open();
  }

  /// Forgets that [codec] was too slow for the server before, for someone who chooses it once more.
  void tryCodecAgain(String? codec) => _planner.slowCodecs.forget(codec);

  /// For a page on which somebody chooses a quality.
  QualityForecaster newForecaster() => QualityForecaster(client: _client, planner: _planner, files: _files);

  /// Whether what is on comes from this device.
  bool get isFromHere => _plan?.isHere ?? false;

  /// What of the title that is on plays from this device, now or once somebody wants that, with the sound and the subtitles
  /// that are on. That can be another version of it. Null when only the server has them all.
  MediaSourceInfo? get fileHere {
    final playing = state.value;
    final PlaybackState(:item, :source, :audioIndex) = playing;
    if (item == null || source == null) {
      return null;
    }

    MediaSourceInfo? find(MediaSourceInfo version, int? audioIndex) =>
        _planner.findFileHere(item.id!, version: version, audioIndex: audioIndex);
    if (isFromHere) {
      return find(source, audioIndex);
    }

    final requests = [
      _mapRequest(
        playing,
        maxBitrate: qualitySteps.first,
        delivery: _findDelivery(item, source, look: _expectLook(source), isMadeAnew: false),
        areSubtitlesDrawnIn: _areSubtitlesDrawnIn,
      ),
      for (final version in item.mediaSources.where((version) => version.id != source.id))
        _mapExpected(item, version, carryTracks(previous: playing, next: version)),
    ];
    final request = requests.where((request) => !_planner.needsServer(request)).firstOrNull;
    return request == null ? null : find(request.source, request.audioIndex);
  }

  /// Has what is on sent by the server for this time, although it is on this device as well: in the quality of [limit]. With
  /// null it plays from here again.
  Future<void> playFromServer(BitrateLimit? limit) {
    _isServerWanted = limit != null;
    if (limit != null) {
      _setLimit(limit);
    }
    _wanted = null;
    _look = _HdrLook.unknown;
    _beginAtBest(state.value.item, state.value.source);
    return _open();
  }

  /// This device goes out to the server along another line now. What plays goes on for as long as it comes in, and is opened
  /// again as soon as it does not, with what [findLimit] says then.
  void changeLine(Future<BitrateLimit> Function() findLimit) {
    _findLimit = findLimit;
    _isLineOld = true;
    // It is judged by what comes in from now on.
    _judge = _newJudge();
  }

  /// Keeps to [limit] from here on. What plays is only opened again when that makes it better or worse. Someone who
  /// insisted on the file keeps it.
  Future<void> adaptTo(BitrateLimit limit) async {
    final PlaybackState(:phase, :source) = state.value;
    final isOpen = _session != null || phase == PlaybackPhase.loading;
    if (!isOpen || (_plan?.isHere ?? false) || chosenDelivery == Delivery.original) {
      return;
    }

    int cap(int bitrate) => min(bitrate, source?.bitrate ?? bitrate);
    final before = _bitrateLimit;
    final mostBefore = _automaticBitrate;
    final isOtherPicture = limit.custom != state.value.custom;
    _keepTo(limit);
    // Of one line that costs something as little is known as of the next, and mobile data that was gone for a moment is
    // another one, too. What plays shows soon enough what it carries.
    if (limit.automatic case final int most when mostBefore != null && before <= most) {
      final isAlike = most == mostBefore && _isFollowing;
      _foundBitrate = isAlike || before > _bitrateLimit ? before : null;
    }
    if (isOtherPicture) {
      _beginAtBest(state.value.item, source);
    }
    if (isOtherPicture || cap(_bitrateLimit) != cap(before)) {
      await _open();
    }
  }

  void _keepTo(BitrateLimit limit) {
    _setLimit(limit);
    _forgetLine();
  }

  void _setLimit(BitrateLimit limit) {
    _findLimit = null;
    _measuredBitrate = limit.measured;
    _automaticBitrate = limit.automatic;
    _set(maxBitrate: () => limit.chosen, isAutomatic: limit.automatic != null, custom: () => limit.custom);
  }

  Future<void> setVolume(PlaybackVolume next) async {
    await turnVolume(next);
    _reportProgress();
  }

  /// Leaves it to [setVolume] to tell the server where it ends.
  Future<void> turnVolume(PlaybackVolume next) {
    volume.value = next;
    return _applyVolume();
  }

  /// How far to turn down what plays now, so that it is as loud as everything else.
  Future<void> setLoudness(double loudness) async {
    if (loudness != _loudness) {
      _loudness = loudness;
      await _applyVolume();
    }
  }

  Future<void> _applyVolume() => _command((session) => session.setVolume(volume.value.factor * _loudness));

  Future<void> retry() {
    if (state.value.problem == PlaybackProblem.serverUnreachable || _refusals > 0) {
      // What an outage cost in quality says nothing about the time after it. Nor does a channel that did not come.
      _beginAtBest(state.value.item, state.value.source);
    }
    return _open();
  }

  /// Gives the player back to the device while the app is out of sight. [play] carries on from here.
  Future<void> suspend() async {
    final phase = state.value.phase;
    if (phase != PlaybackPhase.loading && phase != PlaybackPhase.playing && phase != PlaybackPhase.paused) {
      return;
    }

    _attempt++;
    isPaused.value = true;
    _set(phase: PlaybackPhase.paused, isStalled: false);
    await _close();
  }

  /// Shows the picture again that [suspend] took away, and leaves it to [play] to carry on.
  Future<void> showAgain() async {
    if (state.value.phase == PlaybackPhase.paused && _session == null) {
      await _open();
    }
  }

  /// Takes [item] for what is on: the same title without its picture, or with it again. The sound goes on where it is.
  /// Once the picture has been out of sight for a while, it does not come in any more either. [findLimit] says what the
  /// line may carry for the title as it is from now on.
  Future<void> turnInto(BaseItemDto item, {required Future<BitrateLimit> Function() findLimit}) async {
    _set(item: item);
    _unseen = item.isSoundAlone ? (at: _now(), findLimit: findLimit) : null;
    final isMissing = !item.isSoundAlone && (_session == null || _isOpenForSound);
    final mustOpen = switch (state.value.phase) {
      PlaybackPhase.loading => true,
      PlaybackPhase.playing || PlaybackPhase.paused => isMissing,
      _ => false,
    };
    if (mustOpen) {
      _findLimit = findLimit;
      _beginAtBest(item, state.value.source);
      await _open();
    }
  }

  /// Whether a picture comes in that nobody has seen for a while. Only the server knows where someone is in what grows, and
  /// what is on this device costs nothing.
  bool get _isPictureWasted {
    final unseen = _unseen;
    final isElsewhere = !(_plan?.isHere ?? true) && !state.value.isGrowing;
    final isIdle = !isSeeking.value && !_isChangingQuality;
    return unseen != null &&
        !_isOpenForSound &&
        isElsewhere &&
        isIdle &&
        _now().difference(unseen.at) >= unseenPictureLimit;
  }

  /// Goes over to the sound alone, for which the server is asked while the one that is on still plays. Where it makes none,
  /// that one just goes on.
  Future<void> _dropPicture(PlayerSession session) async {
    final unseen = _unseen!;
    bool isStale() => session != _session || unseen != _unseen;
    _isChangingQuality = true;
    try {
      final limit = await unseen.findLimit();
      final most = limit.chosen ?? limit.measured ?? qualitySteps.first;
      final plan = await _planner.plan(_mapRequest(state.value, maxBitrate: most, delivery: Delivery.original));
      final isFile = plan.method == PlayMethod.directPlay;
      if (isStale() || isFile) {
        _unseen = isStale() ? _unseen : null;
        return await _reporter.abandon(plan);
      }

      _keepTo(limit);
      _beginAtBest(state.value.item, state.value.source);
      await _open(given: plan);
    } on Exception catch (error) {
      _logger.debug('The picture still comes in: $error');
      _unseen = isStale() ? _unseen : null;
    } finally {
      if (session == _session) {
        _isChangingQuality = false;
      }
    }
  }

  /// Leaves out the rest, as if it had been watched to the end.
  Future<void> finish() async {
    if (_isStarted) {
      await _finish();
    }
  }

  /// Pausing from here on is meant for what comes next.
  Future<void> stop() async {
    _attempt++;
    interruption.value = null;
    isPaused.value = false;
    _set(phase: PlaybackPhase.stopped);
    final closing = _close();
    unawaited(_reporter.end());
    _dropStyled();
    // The last report has the place by now.
    position.value = reach.value = Duration.zero;
    await closing.timeout(closingLimit, onTimeout: () {});
  }

  /// Completes when the player of whatever was on is closed, which can take longer than [stop] waits.
  Future<void> get closed => _turns.take(() async {});

  /// Completes when the server knows all there is to tell so far.
  Future<void> get reported => _reporter.isDone;

  /// Whether the server is to note nothing of what plays.
  Observable<bool> get isUnnoted => _reporter.isUnnoted;

  /// Follows the player's position, subtitles, stalls and progress reports.
  Future<void> tick() async {
    final session = _session;
    final phase = state.value.phase;
    if (session == null || !_isStarted || _isTicking) {
      return;
    }

    _updateReach();
    _leaveQuality();
    if (!_isChangingQuality) {
      _next?.leave(position.value);
    }
    unawaited(liveStats.keepUp(isJudged: _isFollowing && !_isChangingQuality));
    if (_isCatchingUp && !(session is GrowingSession && session.isCatchingUp)) {
      _isCatchingUp = false;
      if (isBehind) {
        unawaited(seekTo(reach.value));
      }
    }
    if (isSeeking.value && session is AnewSession && session.isLeaving.value) {
      // The jump itself has not begun yet.
      _movedAt = _now();
    }
    if (isSeeking.value && _now().difference(_movedAt!) >= _seekLimit) {
      _logger.debug('Seek got stuck');
      return _isBetterRepackaged ? _repackage(_isLost) : _open(isSecondTry: true, from: _furtherBack);
    }

    if (phase == PlaybackPhase.paused) {
      _reportProgressWhenDue();
      return;
    }

    if (phase != PlaybackPhase.playing) {
      return;
    }

    _isTicking = true;
    final seeks = _seeks;
    Duration? current;
    try {
      current = isSeeking.value ? null : await session.getPosition().timeout(positionLimit);
    } on PlayerException catch (error) {
      _logger.debug('Position unavailable: $error');
    } on TimeoutException {
      _logger.debug('Position unavailable: no answer');
    } finally {
      _isTicking = false;
    }
    if (session != _session || state.value.phase != PlaybackPhase.playing) {
      return;
    }

    final isNews = current != null && seeks == _seeks;
    if (isNews) {
      final wasAstray = _isAstray;
      final isFarOff = _isFarOff(current);
      _isAstray = isFarOff || _isLate(current);
      if (_isAstray && wasAstray) {
        if (!isFarOff) {
          return unawaited(_goFurtherBack(current));
        }

        final reason = 'is at $current instead of ${position.value}';
        return _jump == null ? _recover(reason) : _repackage(reason);
      }

      if (_isAstray) {
        return;
      }
    }

    if (isNews && current != position.value) {
      _moved += current - position.value;
      position.value = current;
      _watched += _now().difference(_seenAt!);
      unawaited(_noteDrought(session));
      _movedAt = _now();
      if (_jump case (:final watched, to: _, at: _, arrival: _) when _watched - watched >= landedAfter) {
        _jump = null;
      }
      _setStalled(false);
      _learnRefusal();
      _showSubtitleAt(current);
    }
    if (current != null) {
      _seenAt = _now();
      unawaited(_checkLook(session));
      unawaited(_followRange(session));
    }
    if (_isPictureWasted) {
      return _dropPicture(session);
    }

    unawaited(_followLine(session));
    await _checkForStall();
    _reportProgressWhenDue();
  }

  /// Whether the quality of what plays follows the line. Someone who insisted on the file keeps it, and what is still being
  /// made never comes in faster than it is watched, which shows nothing.
  bool get _isFollowing =>
      _judge != null && _wanted != Delivery.original && !state.value.isGrowing && _plan != null && !_plan!.isHere;

  Future<void> _followLine(PlayerSession session) async {
    final (judge, plan) = (_judge, _plan);
    if (judge == null || plan == null || !_isFollowing) {
      return;
    }
    if (_isChangingQuality) {
      return _checkChange();
    }
    if (isSeeking.value || !_canLowerQuality) {
      return;
    }

    final PlaybackState(:item, :source, :duration, :speed) = state.value;
    final isSong = item?.isHeard ?? false;
    final steps = isSong ? musicQualitySteps : _qualities?.keys ?? automaticQualitySteps;
    final current = _neededRate;
    final isWhole = current >= (source?.bitrate ?? double.infinity);
    final next = !current.isFinite
        ? null
        : judge.choose(
            liveStats.samples.value,
            steps: isWhole ? steps.where((step) => step < current) : steps,
            current: current.round(),
            isMade: plan.method == PlayMethod.transcode,
            left: duration - position.value,
            speed: speed,
            cost: _qualities == null ? _changeCost : null,
            whole: _qualities == null || isWhole ? null : source?.bitrate,
          );
    lineSpeed.value = judge.speed;
    // Whoever listens hears the gap, so only the next song gets better.
    if (next == null || (isSong && next > current)) {
      return;
    }

    _isChangingQuality = true;
    try {
      final other = await _prepareQuality(next, session: session, judge: judge);
      if (other == null) {
        return judge.noteGivenUp();
      }

      judge.noteChange();
      _logger.debug('The line carries ${judge.speed?.usable} bits a second, so on with $next');
      await _changeQuality(next, to: other, before: plan);
    } finally {
      if (session == _session) {
        _isChangingQuality = false;
      }
    }
  }

  /// Whether the player goes over to it by itself.
  bool _isInPlace(PlaybackPlan plan, int bitrate) =>
      (_qualities?.containsKey(bitrate) ?? false) && plan.method == PlayMethod.transcode;

  /// Has everything ready for another quality while what is on still plays. Null where nothing comes of it.
  Future<PlaybackPlan?> _prepareQuality(int bitrate, {required PlayerSession session, required LineJudge judge}) async {
    final isLess = bitrate < _neededRate;
    if (!isLess && !await _isServerAhead()) {
      return null;
    }

    final PlaybackPlan plan;
    final askedAt = _now();
    try {
      plan = _qualities?[bitrate] ?? await _planner.plan(_describe(bitrate));
    } on Exception catch (error) {
      _logger.debug('No other quality: $error');
      _canLowerQuality = error is! NoPlayableStream && _canLowerQuality;
      return null;
    }

    final isInPlace = _isInPlace(plan, bitrate);
    // Another line has another judge, and one that has fallen since carries no more than before.
    bool isStale() =>
        session != _session || judge != _judge || (!isInPlace && (isSeeking.value || (!isLess && _isRoomGone)));
    final (waiting, list) = (_leastWaiting, _list);
    if (!isInPlace && !isStale()) {
      final isMade = await _warmUp(plan, from: position.value);
      final took = _now().difference(askedAt);
      _changeTook = isMade ? (took < mostChangeWork ? took : mostChangeWork) : _changeTook;
      if (!isStale()) {
        await _fetchNext(plan, bitrate: bitrate, rate: judge.speed?.usable ?? bitrate, isLess: isLess);
      }
    }
    // A line that was only slow for a moment has brought more by the time that all of this is ready.
    final hasMore =
        _leastWaiting > waiting + pieceLength * piecesBeforeChange ||
        LineJudge.keepsUp(liveStats.samples.value, speed: state.value.speed);
    // And what the server or the line does not bring would not come for the player either.
    final next = _next;
    final isGivenUp = next != null && !_isNearlyDry && (next.hasFailed || (isLess && hasMore));
    if (isStale() || (!isInPlace && isGivenUp)) {
      if (session == _session) {
        _dropNext();
        _list = list;
      }
      await _reporter.abandon(plan);
      return null;
    }
    return plan;
  }

  Future<void> _changeQuality(int bitrate, {required PlaybackPlan to, required PlaybackPlan before}) async {
    _foundBitrate = bitrate;
    if (!_isInPlace(to, bitrate)) {
      // The picture goes on where the pieces that are here begin.
      position.value = _next?.findStart(position.value) ?? position.value;
      return _open(given: to);
    }

    // It has the time that the piece on its way still takes.
    unawaited(_warmUp(to, from: liveStats.samples.value.lastOrNull?.loaded ?? position.value));
    _qualities![bitrate] = _plan = to;
    _leaveQuality(isAtOnce: true);
    _left = (plan: before, at: _now());
    await _command((session) => session.setBitrate(bitrate));
    _reportProgress();
  }

  /// Whether nobody has to wait for the server. A player that does not say what it has rests after each piece when the
  /// server is slow, just as it does when it has enough.
  Future<bool> _isServerAhead() async {
    final room = _planner.room;
    final view = liveStats.view;
    if (room == null || _plan?.method != PlayMethod.transcode) {
      return true;
    }

    await _askProgress(view);
    if (liveStats.conversion.made == null) {
      // One that is done says nothing, and so does any other now and then.
      await Future<void>.delayed(conversionSilence);
      await _askProgress(view);
    }
    final wanted = position.value + room.pieces + serverLead;
    final made = liveStats.conversion.made;
    return made != null && made >= (wanted < state.value.duration ? wanted : state.value.duration);
  }

  Future<void> _askProgress(LiveView view) async => liveStats.hear(
    await VideoExtras(client: _client, logger: _logger).getConversion(),
    asked: view,
  );

  /// The list of the pieces comes with another quality, and that of a long film is large.
  ChangeCost get _changeCost => switch (_changeTook) {
    null => (
      work: firstChangeWork,
      bits: state.value.duration.inMilliseconds ~/ pieceLength.inMilliseconds * pieceEntryBits,
    ),
    final took => (work: took, bits: 0),
  };

  /// Has the first pieces of another quality on this device by the time that the player is opened again for it, and waits for
  /// that. What waits to be shown until then is still seen. [rate] is what the line carries.
  Future<void> _fetchNext(PlaybackPlan plan, {required int bitrate, required int rate, required bool isLess}) async {
    final list = state.value.source?.videoStream == null ? null : await _findList(plan);
    final relay = _relay;
    final room = mostBytesBeforeChange * 8 ~/ (bitrate * pieceLength.inSeconds);
    if (list == null || relay == null || list.pieces.isEmpty || room == 0) {
      return;
    }

    // They get half of the line, and the one that is on when they are here is the first that counts.
    final half = rate / 2;
    final loading = pieceLength * (piecesBeforeChange * bitrate / half);
    final lost = 1 - half / _neededRate;
    final waiting = _leastWaiting;
    final isLasting = lost <= 0 || waiting > (loading + pieceLength) * lost;
    _dropNext();
    _next = NextPieces(
      list: list,
      relay: relay,
      count: min(piecesBeforeChange, room),
      from: position.value + (isLasting ? loading + pieceLength : waiting * (1 / lost) - nearlyDry * 2),
    );
    final change = _change = (isLess: isLess, isDone: Completer());
    _checkChange();
    await change.isDone.future;
  }

  Duration get _leastWaiting => liveStats.samples.value.lastOrNull?.least ?? Duration.zero;

  bool get _isNearlyDry {
    final least = liveStats.samples.value.lastOrNull?.least;
    return state.value.isStalled || (least != null && least < nearlyDry);
  }

  /// Whether the line has fallen, so that it would not carry a better quality any more.
  bool get _isRoomGone {
    final least = liveStats.samples.value.lastOrNull?.least;
    return state.value.isStalled || (least != null && least < roomLimit);
  }

  void _checkChange() {
    final (change, next) = (_change, _next);
    if (change == null || next == null || change.isDone.isCompleted) {
      return;
    }

    next.follow(position.value, isStuck: state.value.isStalled);
    final canBegin = _isNearlyDry && next.findStart(position.value) != null;
    final isGivenUp = isSeeking.value || (!change.isLess && _isRoomGone);
    if (canBegin || next.isReady(position.value) || isGivenUp) {
      change.isDone.complete();
    }
  }

  void _dropNext() {
    if (_next case final NextPieces next) {
      next.drop();
      _ownBytes += next.received;
      _next = null;
    }
    if (_change case (:final isDone, isLess: _) when !isDone.isCompleted) {
      isDone.complete();
    }
    _change = null;
  }

  void _leaveQuality({bool isAtOnce = false}) {
    final left = _left;
    if (left == null || (!isAtOnce && _now().difference(left.at) < leftQualityRest)) {
      return;
    }

    _left = null;
    if (left.plan != _plan) {
      unawaited(_reporter.endLate(left.plan));
    }
  }

  /// The server takes a moment to begin to convert. This has it make the piece that comes next, going on [from] there. Says
  /// whether it has.
  Future<bool> _warmUp(PlaybackPlan plan, {required Duration from}) async {
    final relay = _relay;
    // A song is there in a moment.
    final list = state.value.source?.videoStream == null ? null : await _findList(plan);
    final next = list?.pieceAt(from);
    if (relay == null || next == null) {
      return false;
    }

    try {
      return await relay.getSize(next.uri) != null;
    } on PlayerException catch (error) {
      _logger.debug('Not ready beforehand: $error');
      return false;
    }
  }

  /// What the screen shows right now. Null when nothing plays, or the device does not say.
  Future<ShownRange?> getShownRange() async => _session?.getShownRange();

  /// Null when nothing plays, or the device does not say.
  Future<PictureWork?> getPictureWork() async => _session?.getPictureWork();

  /// A device that does not say what it shows is taken to show HDR as HDR, for as long as it gets the picture of the file.
  Future<void> _followRange(PlayerSession session) async {
    if (_isSoundAlone || !ShownRanges.isHdr(state.value.source)) {
      return;
    }

    final shown = await session.getShownRange();
    if (session == _session) {
      isInHdr.value = shown == null ? _isPictureOfFile : shown.range != VideoRangeType.sdr;
    }
  }

  /// Has the video converted when it is in HDR but the screen is not. The server knows how to make that look right, and
  /// so do some players.
  Future<void> _checkLook(PlayerSession session) async {
    final source = state.value.source;
    final isOpen = _look == _HdrLook.unknown || _look == _HdrLook.doubtful;
    if (_ranges == null || _isSoundAlone || !isOpen || _moved < rangeCheckAfter || !ShownRanges.isHdr(source)) {
      return;
    }

    _moved = Duration.zero;
    final shown = await session.getShownRange();
    if (session != _session) {
      return;
    }

    final isInHdr = shown != null && shown.range != VideoRangeType.sdr;
    if (shown == null || isInHdr || shown.isConverted) {
      _look = _HdrLook.asMade;
      if (isInHdr) {
        _ranges.learn(source!, isBright: true);
      }
      return;
    }

    if (_look == _HdrLook.unknown) {
      _look = _HdrLook.doubtful;
      return;
    }

    _look = _HdrLook.asMade;
    if (!await _isPictureKept() || session != _session) {
      return;
    }

    _ranges.learn(source!, isBright: false);
    _logger.debug('Shown without HDR, so the server converts it');
    _look = _HdrLook.converted;
    _delivery = Delivery.converted;
    _notices.add(PlaybackNotice.deliveryChanged);
    await _open();
  }

  /// Whether the picture comes from a file without the server, and is that of the title as it was.
  bool get _isPictureOfFile => _plan?.method == PlayMethod.directPlay && (_plan!.copy?.isPictureKept ?? true);

  /// Whether the server leaves the picture alone. It does while it only changes the sound or the wrapping.
  Future<bool> _isPictureKept() async {
    if (_plan?.method == PlayMethod.directPlay) {
      return _isPictureOfFile;
    }

    final conversion = await VideoExtras(client: _client, logger: _logger).getConversion();
    return conversion?.isVideoDirect ?? false;
  }

  /// A pale picture is better than none.
  bool _acceptLook() {
    if (_look != _HdrLook.converted) {
      return false;
    }

    _keptPale.add(state.value.source?.id);
    _look = _HdrLook.accepted;
    _delivery = _firstDelivery(state.value.item, state.value.source);
    return true;
  }

  /// [notice] is for when the server has handed out a stream. [from] is where the player begins when that is not where
  /// the video goes on. [given] is what the server has said beforehand.
  Future<void> _open({bool isSecondTry = false, PlaybackNotice? notice, Duration? from, PlaybackPlan? given}) async {
    if (state.value.source == null) {
      return;
    }

    final wanted = position.value;
    final attempt = ++_attempt;
    bool isStale() => attempt != _attempt;
    _set(phase: PlaybackPhase.loading, isStalled: false);
    final list = given == null ? null : _list;
    final next = given == null ? null : _next;
    if (next != null) {
      _next = null;
    }
    await _close();
    if (isStale()) {
      next?.drop();
      given == null ? null : unawaited(_reporter.abandon(given));
      return;
    }

    _list = list;
    _next = next;

    if (state.value.isLive) {
      position.value = reach.value = Duration.zero;
    }

    // Again when the line changed meanwhile. What the server has said beforehand is for this one.
    for (
      var find = _findLimit;
      given == null && find != null && _planner.needsServer(_describe(_bitrateLimit));
      find = _findLimit
    ) {
      final limit = await find();
      if (isStale()) {
        return;
      }

      if (find == _findLimit) {
        final wasFirst = _delivery == _firstDelivery(state.value.item, state.value.source);
        _keepTo(limit);
        _delivery = wasFirst ? _firstDelivery(state.value.item, state.value.source) : _delivery;
      }
    }

    final current = state.value;
    try {
      final plan = given ?? await _prepare(_describe(_bitrateLimit), isStale);
      if (plan == null) {
        return;
      }

      // Known from here on, so that closing also tells the server, whatever happens next.
      _plan = plan;
      _isLineOld = false;
      if (current.isGrowing) {
        _showTracks(plan.source);
      }
      if (plan.copy?.audioIndex case final int inside) {
        _set(audioIndex: inside);
      }
      if (_isFarIn) {
        return await _openIndexed(notice: notice);
      }

      if (notice != null) {
        _notices.add(notice);
      }
      final what = describeSource(plan.source, audioIndex: current.audioIndex, subtitleIndex: current.subtitleIndex);
      _logger.debug('Opening ${plan.method.value} as ${_delivery.name}: $what');
      final session = await _turns.take(() async {
        if (isStale()) {
          return null;
        }

        final opened = await _openPlayer(plan, isSecondTry: isSecondTry);
        if (!isStale()) {
          return opened;
        }

        await opened.close();
        return null;
      });
      if (session == null) {
        return;
      }

      _session = session;
      _judge?.noteOpening();
      _events = session.events.listen(_onEvent);
      // A channel starts now. A recording starts where the viewer is, which at first is its beginning.
      final told = state.value.isLive ? null : _openedAt;
      await session.prepare(start: told);
      if (isStale()) {
        return;
      }

      // A song that began by itself has the volume that was right when it was named.
      if (isGapless || volume.value.factor * _loudness < 1) {
        await _applyVolume();
      }
      final needsTrack = _hasAllTracks && state.value.audioStreams.length > 1;
      final hasTrack = !needsTrack || await _pickAudioTrack(session);
      if (isStale()) {
        return;
      }

      if (!hasTrack) {
        _delivery = Delivery.repackaged;
        return await _open();
      }

      // Someone may have jumped meanwhile.
      if (_isFarIn) {
        return await _openIndexed();
      }

      final isStillWanted = position.value == wanted;
      final beginning = _begin(session, isStale, told: told, from: isStillWanted ? from : null);
      // A video that is still being made plays on from somewhere else in the end.
      final isPatient = isSecondTry && current.isGrowing;
      final hasBegun = await (isPatient ? beginning.then((_) => true) : _isInTime(beginning, session));
      if (isStale()) {
        return;
      }

      if (!hasBegun && _openedAt > Duration.zero && _isBetterRepackaged) {
        return await _repackage(_isLost);
      }

      if (!hasBegun && _dropIndexHelp()) {
        _logger.debug('What the server made of the file never began');
        return await _open();
      }

      if (!hasBegun && isSecondTry) {
        throw const PlayerException('No answer to the first seek');
      }

      if (!hasBegun) {
        _logger.debug('The first seek got stuck, opening again');
        return await _open(isSecondTry: true);
      }

      if (_earlyFailure case PlayerFailed(:final reason, :final isRefusal)) {
        throw PlayerException(reason, isRefusal: isRefusal);
      }
    } on PlayerMissing catch (error) {
      if (isStale()) {
        return;
      }

      _logger.error('Nothing can play', error);
      return _fail(error);
    } on PlayerException catch (error) {
      return isStale() ? null : _recover(error.reason, isRefusal: error.isRefusal, isServers: error is StreamRefused);
    } on Exception catch (error, stack) {
      if (isStale()) {
        return;
      }

      if (error is NoPlayableStream && _foundBitrate != null) {
        _logger.debug('Lower quality refused: $error');
        _foundBitrate = null;
        _canLowerQuality = false;
        return _open();
      }

      if (error is! ServerUnreachable && _dropIndexHelp()) {
        _logger.debug('Not repackaged: $error');
        return _open();
      }

      if (error is! ServerUnreachable && _giveUpCustom()) {
        _logger.debug('Not made as somebody wants it: $error');
        return _open(notice: PlaybackNotice.deliveryChanged);
      }

      if ((error is NoPlayableStream && _acceptLook()) || _goBackToDecoder()) {
        _logger.debug('Not converted: $error');
        return _open();
      }

      _logger.error('Playback could not start', error, stack);
      return _fail(error);
    }

    _isStarted = true;
    _refusals = 0;
    _startedAt = _movedAt = _seenAt = _reportedAt = _now();
    _set(phase: isPaused.value ? PlaybackPhase.paused : PlaybackPhase.playing, plan: _plan);
    unawaited(_reporter.start(_snapshot(_plan!)));
    if (_isChoiceUntold) {
      _reportProgress();
    }
    unawaited(_applySpeed());
    if (_session case GrowingSession(hasMissedStart: true)) {
      _notices.add(PlaybackNotice.startMissed);
    }
    // A seek made while loading moved the position after it was used.
    if (position.value != _openedAt) {
      unawaited(_jumpTo(position.value));
    }
    // These can take minutes, and nothing else has to wait for them.
    unawaited(_loadSubtitles());
  }

  /// How what is on is asked for.
  PlaybackRequest _describe(int maxBitrate) => _mapRequest(
    state.value,
    areSubtitlesDrawnIn: _areSubtitlesDrawnIn,
    maxBitrate: maxBitrate,
    delivery: _delivery,
    isForced: chosenDelivery == Delivery.original && !_areSubtitlesDrawnIn,
    custom: _custom,
    isFromServer: _isServerWanted,
  );

  PlaybackRequest _mapRequest(
    PlaybackState wanted, {
    required int maxBitrate,
    required Delivery delivery,
    bool isForced = false,
    bool areSubtitlesDrawnIn = false,
    CustomQuality? custom,
    bool isFromServer = false,
  }) => PlaybackRequest(
    itemId: wanted.item!.id!,
    source: wanted.source!,
    kind: wanted.item!.isSoundAlone ? MediaType.video : wanted.item!.mediaType ?? MediaType.video,
    isSoundAlone: wanted.item!.isSoundAlone,
    audioIndex: wanted.audioIndex,
    subtitleIndex: wanted.subtitleIndex,
    areSubtitlesDrawnIn: areSubtitlesDrawnIn,
    maxBitrate: maxBitrate,
    delivery: delivery,
    isForced: isForced,
    custom: custom,
    isFromServer: isFromServer,
  );

  /// How long a jump may take. A video that is still being made is only moved around in what there is of it.
  Duration get _seekLimit {
    if (isSeeking.value && _isHelpWanted) {
      return lostLimit;
    }

    // Without the server's help a file without an index takes as long as it takes.
    final isUnaided = _indexHelp == _IndexHelp.failed;
    final isMadeOnTheWay = _plan?.method != PlayMethod.directPlay && !state.value.isGrowing;
    return isUnaided || isMadeOnTheWay ? convertedSeekLimit : seekLimit;
  }

  /// [told] is where the player was told that it will begin, and may have.
  Future<void> _begin(PlayerSession session, bool Function() isStale, {Duration? told, Duration? from}) async {
    if (session is! GrowingSession) {
      final wanted = _backTo = position.value;
      _openedAt = from ?? await _findStart(wanted);
      if (isStale()) {
        return;
      }

      if (position.value == wanted) {
        position.value = _openedAt;
      }
      if (_openedAt > Duration.zero || (told ?? Duration.zero) > Duration.zero) {
        _noteJump(session, to: _openedAt);
        await session.seek(_openedAt);
      }
    }
    // Play and pause may be pressed while the player is still busy with the last one. Null, because a song may have begun
    // by itself.
    for (bool? isStill = isGapless ? null : true; isStill != _isPauseWanted && !isStale();) {
      isStill = _isPauseWanted;
      await (isStill ? session.pause() : session.play());
    }
  }

  /// Whether [beginning] is over within the time for a jump. One that waits for a player to close has not begun yet.
  Future<bool> _isInTime(Future<void> beginning, PlayerSession session) async {
    final isLate = Completer<bool>();
    Timer? limit;
    void count(bool isLeaving) {
      limit?.cancel();
      limit = isLeaving ? null : Timer(_seekLimit, () => isLate.complete(false));
    }

    final isLeaving = session is AnewSession ? session.isLeaving : Observable(false);
    count(isLeaving.value);
    final stopListening = isLeaving.listen(count);
    try {
      return await Future.any([beginning.then((_) => true), isLate.future]);
    } finally {
      stopListening();
      limit?.cancel();
    }
  }

  /// Sent elsewhere right after it has begun, a player makes the server begin twice. [isSecondTry] waits for the list of
  /// pieces instead, and has it begin there.
  Future<PlayerSession> _openPlayer(PlaybackPlan plan, {bool isSecondTry = false}) async {
    _openedAt = position.value;
    _isOpenForSound = _isSoundAlone;
    if (plan.isOneWay) {
      return SoundSession(uri: plan.uri, player: _player);
    }

    final relay = _relay;
    final picture = _isSoundAlone ? null : _expectPicture(plan.source);
    if (relay == null || !state.value.isGrowing) {
      Future<PlayerSession> open(Uri uri) => _player.open(
        uri,
        isGrowing: isGrowingList(plan.uri),
        picture: picture,
        hasSound: _hasSound(plan),
        isSoundAlone: _isSoundAlone,
      );
      final isWhole = _planner.beginsAnywhere || _openedAt == Duration.zero;
      final list = isWhole ? null : await (isSecondTry ? _findList(plan) : _findListHere(plan));
      return relay == null || list == null
          ? open(await _offerQualities(plan) ?? await _offerList(plan) ?? plan.uri)
          : PieceSession(
              list: list,
              offer: (start) => relay.offer(() async => _write(list, from: start)),
              open: open,
              hangUp: relay.hangUp,
            );
    }

    return GrowingSession(
      uri: plan.uri,
      player: _player,
      relay: relay,
      canPlayerSeek: _planner.canSeekGrowing,
      piecesAhead: _planner.piecesAhead,
      picture: picture,
      isSoundAlone: _isSoundAlone,
      onBegunLate: () => unawaited(_reporter.endLate(plan)),
      now: _now,
    );
  }

  /// Where the player finds everything the server can make of a video whose quality follows the line. Null when it has no
  /// choice.
  Future<Uri?> _offerQualities(PlaybackPlan plan) async {
    final (relay, most, source) = (_relay, _automaticBitrate, state.value.source);
    final isMade = plan.method == PlayMethod.transcode && source?.videoStream != null && !state.value.isGrowing;
    if (relay == null || most == null || !isMade || _isSoundAlone || !_planner.hasQualities) {
      return null;
    }
    // Its pieces begin elsewhere than those of a picture that the server makes.
    if (_planner.isPictureCopied(source!, maxBitrate: _bitrateLimit)) {
      return null;
    }

    final file = source.bitrate ?? qualitySteps.first;
    final steps = automaticQualitySteps.where((step) => step <= most && step < file);
    final offered = {_bitrateLimit: plan, for (final step in steps) step: step == _bitrateLimit ? plan : null};
    try {
      final uri = await relay.offerQualities([...offered.keys], (bitrate) async {
        final list = await _findList(offered[bitrate]);
        return list == null ? null : _write(list);
      });
      _qualities = offered;
      return uri;
    } on PlayerException catch (error) {
      _logger.debug('Only one quality: $error');
      return null;
    }
  }

  /// The player need not fetch a list again that is here already. Null when it is not.
  Future<Uri?> _offerList(PlaybackPlan plan) async {
    final relay = _relay;
    final list = await _findListHere(plan);
    if (relay == null || list == null) {
      return null;
    }

    try {
      return await relay.offer(() async => _write(list));
    } on PlayerException catch (error) {
      _logger.debug('The player fetches the list itself: $error');
      return null;
    }
  }

  Future<WholeList?> _findListHere(PlaybackPlan plan) async => _list?.uri == plan.uri ? _list!.list : null;

  /// With the pieces that are on this device already, where the list is the one of those.
  String _write(WholeList list, {Duration from = Duration.zero}) =>
      _next?.list == list ? _next!.write(from: from) : list.write(from: from);

  /// Only of the file itself is it known what is in there.
  bool _hasSound(PlaybackPlan plan) =>
      plan.method == PlayMethod.directPlay && plan.source.audioStreams.any((stream) => !(stream.isExternal ?? false));

  ExpectedPicture? _expectPicture(MediaSourceInfo source) {
    final video = source.videoStream;
    return video == null
        ? null
        : (
            aspectRatio: source.aspectRatio,
            frameRate: video.referenceFrameRate,
            mayScreenFollow: _isScreenFollowing?.value ?? true,
          );
  }

  void _updateReach() {
    if (!state.value.isGrowing) {
      return;
    }

    final session = _session;
    final known = session is GrowingSession ? session.reach : null;
    // Until the server has said, the clock tells: what is broadcast goes on, also while paused.
    final next = known ?? _openedAt + _now().difference(_startedAt!);
    reach.value = next > position.value ? next : position.value;
  }

  /// Asks the server for a stream. Returns null when that came too late, after giving the stream back.
  ///
  /// Whoever watches waits only for so long. The request itself goes on, because nothing but its answer tells what to
  /// give back.
  Future<PlaybackPlan?> _prepare(PlaybackRequest request, bool Function() isStale) {
    final others = _streams.awaitedOn(_client.baseUrl);
    var isLate = false;
    final answer = _ask(request, others: others, isStale: () => isLate || isStale());
    final inTime = answer.timeout(
      openingLimit,
      onTimeout: () {
        isLate = true;
        // The server is there, so this is not an outage to wait for the end of.
        throw TimeoutException('Still opening');
      },
    );
    _streams.add(_client, answer, awaited: inTime);
    return inTime;
  }

  Future<PlaybackPlan?> _ask(
    PlaybackRequest request, {
    required Set<Future<void>> others,
    required bool Function() isStale,
  }) async {
    for (final other in {...others}) {
      unawaited(other.whenComplete(() => others.remove(other)));
    }
    while (true) {
      try {
        final plan = await _planner.plan(request);
        if (!isStale()) {
          return plan;
        }

        await _reporter.abandon(plan);
        return null;
      } on RequestRejected {
        // A tuner may still be on its way back from a channel that was left or passed over.
        if (others.isEmpty || isStale()) {
          rethrow;
        }

        await Future.any(others);
        if (isStale()) {
          return null;
        }
      }
    }
  }

  void _onEvent(PlayerEvent event) {
    switch (event) {
      case PlayerInterrupted():
        _interrupt(event);
      case PlayerReleased():
        _releases.add(null);
      case PlayerFailed() when !_isStarted:
        _earlyFailure = event;
      case PlayerEnded() when !_isStarted:
        break;
      case PlayerFailed(:final reason, :final isRefusal, :final isDecoderLost):
        unawaited(_recover(reason, isRefusal: isRefusal, isDecoderLost: isDecoderLost));
      case PlayerEnded() when _isCutShort || state.value.isLive:
        _cutAt = position.value;
        unawaited(_recover('Ended at ${position.value} of ${state.value.duration}'));
      case PlayerEnded():
        unawaited(_finish());
    }
  }

  /// The player is not told to pause: having paused by itself, it may go on by itself as well.
  void _interrupt(PlayerInterrupted event) {
    if (_isPauseWanted) {
      return;
    }

    interruption.value = event;
    isPaused.value = true;
    _isCatchingUp = false;
    if (state.value.phase == PlaybackPhase.playing) {
      _showPaused();
      _reportProgress();
    }
  }

  /// Players also report the end when a stream dies early. But files can be wrong about their length too, so an end
  /// that comes again at the same place may be further from the real one.
  bool get _isCutShort {
    final left = state.value.duration - position.value;
    final share = state.value.duration * 0.05;
    final isAgain = _cutAt != null && (position.value - _cutAt!).abs() < samePlace;
    return left > const Duration(minutes: 1) && left > (isAgain || share < cutShortLimit ? share : cutShortLimit);
  }

  Future<void> _finish() async {
    _attempt++;
    // The full length tells the server that this was watched to the end.
    if (state.value.duration > Duration.zero) {
      position.value = state.value.duration;
    }
    // Whoever hears of the end may go on to something else at once, so the report comes first.
    final closing = _close(isAtEnd: true);
    unawaited(_reporter.end());
    _set(phase: PlaybackPhase.ended);
    await closing;
  }

  /// Tries the same delivery again if it had been working, else the next one down.
  Future<void> _recover(
    String reason, {
    bool isRefusal = false,
    bool isServers = false,
    bool isDecoderLost = false,
  }) async {
    _logger.error('Player failed as ${_delivery.name}', reason);
    final attempt = _attempt;
    await _client.route.confirm();
    final isChannel = !_isStarted && (_plan?.isChannel ?? false);
    // Giving back a channel that is not shared takes long enough by itself, unless the server had nothing for it.
    if (isChannel && (isServers || _plan!.isShared)) {
      await Future<void>.delayed(refusedChannelRest * ++_refusals);
    }
    if (attempt != _attempt) {
      return;
    }

    if (_isServerElsewhere || (isChannel && isServers && _refusals < refusedChannelTries)) {
      return _open();
    }

    // What was wrong with a channel has gone by. In a file it stays, also when that is only repackaged.
    if (isDecoderLost && !(_plan?.isChannel ?? false)) {
      _decoderLosses++;
    }
    if (isDecoderLost && _decoderLosses == decoderLossLimit && _delivery != Delivery.converted) {
      _givenToDecoder = _delivery;
      _delivery = Delivery.converted;
      _refusedTo = null;
      return _open(notice: PlaybackNotice.deliveryChanged);
    }

    if (_watched < provenAfter && _dropIndexHelp()) {
      return _open();
    }

    if (_watched < provenAfter && _giveUpCustom()) {
      return _open(notice: PlaybackNotice.deliveryChanged);
    }

    if (_watched < provenAfter) {
      final next = _nextDelivery;
      if (next == null) {
        return _acceptLook() || _goBackToDecoder() ? _open() : _fail(PlayerException(reason));
      }

      final PlaybackState(:item, :source, :isGrowing) = state.value;
      final wasBest = _delivery == _firstDelivery(item, source) || _delivery == _refusedTo;
      final isOfFile = !isGrowing && !_isSoundAlone && _plan?.copy == null;
      _refusedTo = isRefusal && wasBest && isOfFile && _wanted == null ? next : null;
      _delivery = next;
      _notices.add(PlaybackNotice.deliveryChanged);
    }
    await _open();
  }

  /// Any picture is better than none. Returns false when nobody put together what does not come.
  bool _giveUpCustom() {
    if (_delivery != Delivery.converted || !_isMadeAnew) {
      return false;
    }

    _beginAtBest(state.value.item, state.value.source, isCustomGivenUp: true);
    return true;
  }

  /// A video that stops now and then is better than none.
  bool _goBackToDecoder() {
    final before = _givenToDecoder;
    if (before == null || _delivery != Delivery.converted) {
      return false;
    }

    _givenToDecoder = null;
    _delivery = before;
    return true;
  }

  /// Whether what plays was opened at an address the server has left since, or this device has. The player only finds that
  /// nothing comes.
  bool get _isServerElsewhere =>
      _plan != null && !_plan!.isHere && (_isLineOld || _plan!.uri.host != _client.baseUrl.host);

  /// Remembers what plays in the end, and that a file plays after all once someone insisted on it.
  void _learnRefusal() {
    final source = state.value.source!;
    if (_watched < provenAfter) {
      return;
    }

    if (_refusedTo == _delivery) {
      _refused?.learn(source, _delivery);
      _refusedTo = null;
    } else if (chosenDelivery == Delivery.original) {
      _refused?.forget(source);
    }
  }

  Future<void> _fail(Exception error) async {
    _attempt++;
    _set(
      phase: PlaybackPhase.failed,
      problem: switch (error) {
        ServerUnreachable() => PlaybackProblem.serverUnreachable,
        NoPlayableStream(code: PlaybackErrorCode.notAllowed) => PlaybackProblem.notAllowed,
        RequestRejected(statusCode: 401 || 403) => PlaybackProblem.notAllowed,
        PlayerMissing() => PlaybackProblem.noPlayer,
        _ => PlaybackProblem.unplayable,
      },
    );
    await _close();
  }

  Future<void> _close({bool isAtEnd = false}) async {
    _keepShift();
    final session = _session;
    final plan = _plan;
    final events = _events;
    final wasStarted = _isStarted;
    final returnLimit = _isServerElsewhere ? brokenTunerReturnLimit : tunerReturnLimit;
    _leaveQuality(isAtOnce: true);
    _qualities = null;
    _isChangingQuality = false;
    _dropNext();
    _list = null;
    _session = null;
    _plan = null;
    _events = null;
    _isStarted = false;
    _watched = _moved = Duration.zero;
    _seekTarget = null;
    _jump = null;
    _backTo = null;
    _isAstray = false;
    _isCatchingUp = false;
    // What is opened again after this waits for someone.
    interruption.value = null;
    isSeeking.value = isInHdr.value = false;
    _sessionSpeed = 1;
    _earlyFailure = null;
    _clearSubtitles();
    unawaited(events?.cancel());
    final closing = _turns.take(() async {
      if (session != null) {
        _relay?.hangUp();
        await session.close();
      }
    });
    Future<void>? report;
    if (plan != null) {
      final isMade = plan.method != PlayMethod.directPlay && !plan.isChannel;
      final closed = isMade ? _limitClosing(closing, plan) : null;
      report = wasStarted
          ? _reporter.stop(_snapshot(plan, isLeftEarly: !isAtEnd && _isEarly(session)), closed: closed)
          : _reporter.abandon(plan, closed: closed);
    }
    await closing;
    // This report is what gives the tuner back, and the server may have no other for the next channel.
    if (plan?.isChannel ?? false) {
      _streams.add(_client, report!);
      await report.timeout(returnLimit, onTimeout: () {});
    }
  }

  /// Completes when nothing reads what the server makes any more, or after [closingLimit]. A player that takes longer may
  /// have asked for more meanwhile, and the server would go on with that for a minute.
  Future<void> _limitClosing(Future<void> closing, PlaybackPlan plan) async {
    final closed = closing.onError<Exception>((_, _) {});
    await closed.timeout(closingLimit, onTimeout: () => unawaited(closed.then((_) => _reporter.endLate(plan))));
  }

  /// What a channel offers is only known once the server has tuned in. A recording may have ended meanwhile.
  void _showTracks(MediaSourceInfo source) {
    final isNew = state.value.audioIndex == null;
    _set(
      source: source,
      audioIndex: isNew ? source.defaultAudioStreamIndex : null,
      subtitleIndex: isNew ? () => _mapSubtitle(source.defaultSubtitleStreamIndex) : null,
    );
  }

  /// The server writes "no subtitles" as a negative index.
  int? _mapSubtitle(int? index) => index == null || index < 0 ? null : index;

  /// For how long the player shows the same picture, or takes to go on since it was told to.
  Duration get _stoodStill => _now().difference(_movedAt ?? _now());

  Future<void> _checkForStall() async {
    final stoodStill = _stoodStill;
    if (stoodStill < standstillLimit) {
      return;
    }

    _setStalled(true);
    // That has a limit of its own.
    if (isSeeking.value) {
      return;
    }

    if (_isServerElsewhere) {
      return _open();
    }

    final session = _session!;
    final isCodecTooSlow = await _isCodecTooSlow(stoodStill);
    if (session != _session) {
      return;
    }

    if (isCodecTooSlow) {
      return _giveUpCodec();
    }

    // Where the video ends for now, there is nothing to do but wait for more of it.
    if (state.value.isGrowing && reach.value - position.value <= growingEdge) {
      return stoodStill >= growingStallLimit ? _open() : null;
    }

    // Another quality is on its way, which is all that can be done.
    if (_isChangingQuality && _qualities == null && stoodStill < stallLimit * 2) {
      return;
    }

    _standstill
      ..removeWhere((look) => !look.at.isAfter(_movedAt!))
      ..add((at: _now(), arrival: session.getArrival()));
    final patience = _watched >= provenAfter ? stallLimit : _patience;
    final isFollowing = _isFollowing;
    final isTooMuch = !isFollowing || await _isTooMuch(session, isLong: stoodStill >= patience * 2);
    final lower = isTooMuch ? _findLowerQuality() : null;
    _droughts.removeWhere((at) => _now().difference(at) > droughtMemory);
    final isTooOften = lower != null && _droughts.length >= mostDroughts && await _isDrought();
    if (session != _session || (stoodStill < patience && !isTooOften)) {
      return;
    }

    final isStuck = await _isStuckAfterJump(session);
    final isStarved = await _isStarved(session);
    final isWorthWaiting = lower == null && stoodStill < patience * 2 && isStarved;
    if (session != _session) {
      return;
    }

    if (!isWorthWaiting) {
      final line = isStarved ? 'too slow' : 'fast enough, or silent';
      _logger.debug('Stood still for ${stoodStill.inSeconds} s at ${position.value}. The line is $line');
    }
    if (isStuck) {
      return _repackage('stands still after a jump');
    }

    if (!isStarved && _watched < provenAfter && _dropIndexHelp()) {
      return _open();
    }

    // A smaller picture may be within the reach of a slow server. If not, it is no help. On a slow line it is.
    if (_foundBitrate != null && !isTooOften && _acceptLook()) {
      _foundBitrate = null;
      _notices.add(PlaybackNotice.deliveryChanged);
      return _open();
    }

    // Opening it again helps a player that hangs. On a line that is too slow it only costs what has come so far.
    if (isWorthWaiting) {
      return;
    }

    if (lower == null) {
      _patience = patience * 2;
    } else {
      _judge?.noteFall(from: _bitrateLimit);
      _foundBitrate = lower;
      _droughts.clear();
      // Where it follows the line, that is what someone asked for.
      if (!isFollowing) {
        _notices.add(PlaybackNotice.qualityLowered);
      }
    }
    await _open();
  }

  /// Whether the picture stops, or keeps stopping, because the server does not get on with the codec that someone chose. One
  /// that it takes by itself is not to blame: without the choice, the same would come.
  Future<bool> _isCodecTooSlow(Duration stoodStill) async {
    final codec = _custom?.codec;
    final isChosen = _delivery == Delivery.converted && codec != null && codec != _planner.usualCodec;
    // After a jump the server begins anew.
    final isWaiting = stoodStill >= stallLimit || (stoodStill >= droughtLimit && _jump == null);
    final stoppedAt = _movedAt!;
    if (!isChosen || !isWaiting || !await _isServerBehind()) {
      return false;
    }

    _serverWaits
      ..removeWhere((at) => _now().difference(at) > droughtMemory)
      ..add(stoppedAt);
    return stoodStill >= stallLimit || _serverWaits.length > mostDroughts;
  }

  /// Whether the server has nothing more to send of what it makes. On a slow line it would be far ahead of the picture, and
  /// where nobody is ahead of a broadcast, it would make as many pictures a second as that has.
  Future<bool> _isServerBehind() async {
    if (_serverSaid case (:final at, :final isBehind) when _now().difference(at) < serverQuestionRest) {
      return isBehind;
    }

    final PlaybackState(:isGrowing, :source) = state.value;
    final view = liveStats.view;
    final conversion = await VideoExtras(client: _client, logger: _logger).getConversion();
    liveStats.hear(conversion, asked: view);
    final made = liveStats.conversion.made;
    final (rate, wanted) = (conversion?.framerate, source?.videoStream?.referenceFrameRate);
    final isBehind = isGrowing
        ? rate != null && wanted != null && rate < wanted * timelyShare
        : made != null && made < position.value + serverLead;
    _serverSaid = (at: _now(), isBehind: isBehind);
    return isBehind;
  }

  Future<void> _giveUpCodec() {
    final PlaybackState(:item, :source, :custom) = state.value;
    _logger.debug('The server is too slow for ${custom!.codec}');
    _planner.slowCodecs.note(custom.codec!, source!, custom: custom);
    _delivery = _firstDelivery(item, source);
    return _open(notice: PlaybackNotice.codecTooSlow);
  }

  int? _findLowerQuality() {
    final current = min(_bitrateLimit, state.value.source?.bitrate ?? _bitrateLimit);
    return _canLowerQuality && !_isSoundAlone
        ? qualitySteps.where((step) => step <= current * qualityDrop).firstOrNull
        : null;
  }

  int get _bitrateLimit => _foundBitrate ?? state.value.maxBitrate ?? _measuredBitrate ?? qualitySteps.first;

  Future<bool> _pickAudioTrack(PlayerSession session) async {
    final index = state.value.audioIndex;
    final streams = state.value.audioStreams.where((stream) => !(stream.isExternal ?? false)).toList();
    if (!streams.any((stream) => stream.index == index)) {
      return index == null;
    }

    // Some players leave out what they cannot play.
    final known = streams.where(_planner.knowsSound).toList();
    return session.selectAudio((count) {
      final listed = [streams, known].where((streams) => streams.length == count).firstOrNull;
      final ordinal = listed?.indexWhere((stream) => stream.index == index) ?? -1;
      return ordinal < 0 ? null : ordinal;
    });
  }

  bool _isDrawnIn(int? index) => index != null && (_areSubtitlesDrawnIn || _isSubtitle(index, _planner.isDrawnIn));

  bool _isText(int? index) => _isSubtitle(index, canPair);

  bool _isSubtitle(int? index, bool Function(MediaStream stream) test) =>
      state.value.subtitleStreams.any((stream) => stream.index == index && test(stream));

  void _clearSubtitles() {
    _subtitleChanges++;
    _subtitleTurn?.cancel();
    _leaveInner();
    _isWholeAsked = false;
    _subtitles = null;
    _secondSubtitles = null;
    _pgs = null;
    _areSubtitlesTooLarge = false;
    subtitle.value = const SubtitleText();
    subtitlePictures.value = null;
    styledSubtitles.value = null;
    subtitleWait.value = null;
  }

  Future<void> _loadSubtitles() async {
    _clearSubtitles();
    if (_isSoundAlone) {
      return;
    }

    final PlaybackState(subtitleIndex: first, secondSubtitleIndex: second) = state.value;
    final isWanted = _watchSubtitles();
    final inside = await _findInner([if (first != null && !_isDrawnIn(first) && !_isStyledKept(first)) first, ?second]);
    if (!isWanted()) {
      return;
    }

    final served = [
      if (!_isDrawnIn(first) && !inside.containsKey(first)) ?first,
      if (!inside.containsKey(second)) ?second,
    ];
    await Future.wait([_followInner(inside, isWanted: isWanted), _loadServed(served, isWanted: isWanted)]);
  }

  /// Those that come out of the file as it plays.
  Future<void> _followInner(Map<int, _Inner> inside, {required bool Function() isWanted}) async {
    final isStopping = inside.isNotEmpty && _planner.stopsForSubtitles;
    final hasWhole = isStopping && await _fetchWhole(inside.keys).timeout(subtitleHeadStart, onTimeout: () => false);
    if (hasWhole || !isWanted()) {
      return;
    }

    final PlaybackState(subtitleIndex: first, secondSubtitleIndex: second) = state.value;
    if (inside[first] case final _Inner inner) {
      _followFirst(inner, isWanted: isWanted);
    }
    if (inside[second] case final _Inner inner) {
      _followWords(inner, _secondSubtitles = InnerWords(isStyled: inner.track.kind == SubtitleKind.styled));
    }
    if (subtitleOffset.value != Duration.zero) {
      unawaited(_replaceInner());
    }
  }

  /// Those that only the server has.
  Future<void> _loadServed(List<int> served, {required bool Function() isWanted}) async {
    subtitleWait.value = served.any((index) => _isSubtitle(index, EarlySubtitles.areInside)) ? _now() : null;
    try {
      await Future.wait([
        for (final index in served)
          index == state.value.subtitleIndex
              ? _loadFirst(index, isWanted: isWanted)
              : _loadSecond(index, isWanted: isWanted),
      ]);
    } on Exception catch (error, stack) {
      _logger.error('Subtitles failed', error, stack);
      if (isWanted()) {
        _notices.add(PlaybackNotice.subtitlesFailed);
      }
    }
    if (isWanted()) {
      subtitleWait.value = null;
      _showSubtitle();
    }
  }

  /// Has the server get the subtitles out of the video that is on, for which it reads all of it, so that they are there once
  /// somebody turns them on. With [isUsual] that is only done for those who usually read some that nobody else hands out.
  Future<void> expectSubtitles({bool Function(MediaStream stream)? isUsual}) async {
    final PlaybackState(:item, :source, :isGrowing, :subtitleIndex, :secondSubtitleIndex) = state.value;
    if (item == null || source == null || isGrowing || _planner.isHere(item.id!, version: source)) {
      return;
    }

    final usual = source.subtitleStreams.where(
      (stream) => EarlySubtitles.areInside(stream) && !_planner.isDrawnIn(stream) && (isUsual?.call(stream) ?? true),
    );
    if (usual.isEmpty) {
      return;
    }

    final listed = _hasAllTracks ? await _session?.listSubtitles() ?? const <InnerTrack>[] : const <InnerTrack>[];
    final served = usual.map((stream) => stream.index!).where((index) => findInner(listed, source, index) == null);
    final isEnough = isUsual != null && served.length < usual.length;
    // Those that are on it was asked for already, and it gets out all of them at once.
    if (served.isNotEmpty && !isEnough && !served.any({subtitleIndex, secondSubtitleIndex}.contains)) {
      await _early.ask(item.id!, source);
    }
  }

  /// Whether the subtitles that are on by now are still to be shown in the same way.
  bool Function() _watchSubtitles() {
    final change = _subtitleChanges;
    final PlaybackState(subtitleIndex: first, secondSubtitleIndex: second) = state.value;
    return () =>
        change == _subtitleChanges && first == state.value.subtitleIndex && second == state.value.secondSubtitleIndex;
  }

  /// From the server, which reads all of the file first, unless it has done that before.
  Future<void> _loadFirst(int index, {required bool Function() isWanted}) async {
    if (_isSubtitle(index, isPgs)) {
      final PlaybackState(:item, :source) = state.value;
      return _load(
        () => PgsSubtitles.load(_client, _files, itemId: item!.id!, sourceId: source!.id!, index: index, now: _now),
        (loaded) => _pgs = loaded,
        isWanted: isWanted,
      );
    }

    if (!await _loadStyled(index, isWanted: isWanted)) {
      await _load(() => _readWords(index), (loaded) => _subtitles = loaded, isWanted: isWanted);
    }
  }

  Future<void> _loadSecond(int index, {required bool Function() isWanted}) =>
      _load(() => _readWords(index), (loaded) => _secondSubtitles = loaded, isWanted: isWanted);

  Future<Subtitles> _readWords(int index) {
    final PlaybackState(:item, :source) = state.value;
    return Subtitles.load(_client, itemId: item!.id!, sourceId: source!.id!, index: index);
  }

  Future<void> _load<T>(
    Future<T> Function() ask,
    void Function(T loaded) keep, {
    required bool Function() isWanted,
  }) async {
    final loaded = await _untilReady(ask, isWanted: isWanted);
    if (isWanted()) {
      keep(loaded);
    }
  }

  /// Which of these come out of the file as it plays. The server is not asked for them. A version that is on this device
  /// has its subtitles beside it.
  Future<Map<int, _Inner>> _findInner(List<int> wanted) async {
    final session = _session;
    final PlaybackState(:item, :source) = state.value;
    final isUnread = wanted.isEmpty || session == null || session == _silent || !_hasAllTracks;
    if (isUnread || _planner.isHere(item!.id!, version: source)) {
      return const {};
    }

    final listed = await session.listSubtitles();
    return {
      for (final index in wanted)
        if (findInner(listed, source!, index) case final int place)
          index: (index: index, track: listed[place], pieces: session.readSubtitles(place)),
    };
  }

  void _followFirst(_Inner inner, {required bool Function() isWanted}) {
    final kind = inner.track.kind;
    if (kind == SubtitleKind.pictures) {
      final pictures = _pgs = InnerPictures();
      return _follow(inner, (pieces) => pictures.addAll(pieces, moment: clock.position + subtitleOffset.value));
    }

    if (kind == SubtitleKind.text || _subtitleLook?.value == SubtitleLook.own) {
      return _followWords(inner, _subtitles = InnerWords(isStyled: kind == SubtitleKind.styled));
    }

    final PlaybackState(:item, :source) = state.value;
    _inner[inner.index] = inner.pieces.listen((pieces) async {
      if (pieces.firstOrNull case InnerHeader(text: final header)) {
        _innerStyled = StyledSubtitles.begin(
          _client,
          _files,
          itemId: item!.id!,
          source: source!,
          header: header,
          logger: _logger,
        );
        unawaited(_replaceInner());
      }

      final styled = _innerStyled;
      await styled?.add(pieces);
      // All of it may have come from the server by now.
      if (isWanted() && styled == _innerStyled && (styled?.file.events.isNotEmpty ?? false)) {
        styledSubtitles.value = styled;
      }
    }, onError: _onInnerLost);
  }

  void _followWords(_Inner inner, InnerWords words) => _follow(inner, words.addAll);

  void _follow(_Inner inner, void Function(List<InnerPiece> pieces) take) =>
      _inner[inner.index] = inner.pieces.listen((pieces) {
        take(pieces);
        _showSubtitleAt(clock.position);
        if (pieces.any((piece) => piece is InnerGap)) {
          unawaited(_replaceInner());
        }
      }, onError: _onInnerLost);

  /// The server has to do it then, for as long as this plays.
  void _onInnerLost(Object error) {
    _logger.debug('Subtitles do not come out of the file: $error');
    _silent = _session;
    _leaveInner();
    unawaited(_loadSubtitles());
  }

  /// Has those of the server take the place of what comes out of the file, once they are there. Then nothing is missing
  /// that began before a jump, that a shift asks for before the player has read it, or that it could not keep.
  Future<void> _replaceInner() async {
    if (!_isWholeAsked && _inner.isNotEmpty) {
      await _fetchWhole(_inner.keys.toList());
    }
  }

  /// Of the subtitles that are on, those that are [inside] the file. Returns whether they are on now. Until the server has
  /// them that takes minutes, or for ever.
  Future<bool> _fetchWhole(Iterable<int> inside) async {
    _isWholeAsked = true;
    final isWanted = _watchSubtitles();
    try {
      final hasCome = await Future.wait([
        for (final index in inside)
          if (index != state.value.subtitleIndex)
            _loadSecond(index, isWanted: isWanted).then((_) => true)
          else if (_showsStyled(index))
            _loadStyled(index, isWanted: isWanted)
          else
            _loadFirst(index, isWanted: isWanted).then((_) => true),
      ]);
      if (isWanted() && !hasCome.contains(false)) {
        _leaveInner();
        _showSubtitleAt(clock.position);
        return true;
      }
    } on Exception catch (error) {
      _logger.debug('Subtitles go on coming out of the file: $error');
    }
    return false;
  }

  void _leaveInner() {
    for (final pieces in _inner.values) {
      unawaited(pieces.cancel());
    }
    _inner.clear();
    _innerStyled?.close();
    _innerStyled = null;
  }

  /// Returns whether they are shown as the file has them. The words alone are better than nothing. Throws [FileTooLarge]
  /// where they are more than a TV can hold as well.
  Future<bool> _loadStyled(int index, {required bool Function() isWanted}) async {
    if (!_showsStyled(index)) {
      return false;
    }

    final PlaybackState(:item, :source!) = state.value;
    if (_isStyledKept(index)) {
      styledSubtitles.value = _keptStyled!.subtitles;
      return true;
    }

    _dropStyled();
    try {
      final loaded = await _untilReady(
        () => StyledSubtitles.load(
          _client,
          _files,
          itemId: item!.id!,
          source: source,
          index: index,
          logger: _logger,
          shown: _innerStyled,
        ),
        isWanted: isWanted,
      );
      if (!isWanted()) {
        loaded.close();
        return true;
      }

      _keptStyled = (source: source, index: index, subtitles: loaded);
      styledSubtitles.value = loaded;
      return true;
    } on FileTooLarge {
      if (!isWanted()) {
        return true;
      }

      _areSubtitlesTooLarge = _inner.isEmpty;
      rethrow;
    } on Exception catch (error) {
      _logger.debug('Only the words of these subtitles: $error');
      return !isWanted();
    }
  }

  bool _showsStyled(int? index) => _subtitleLook?.value != SubtitleLook.own && _isSubtitle(index, isStyled);

  bool _isStyledKept(int index) => switch ((_keptStyled, state.value.source)) {
    (final kept?, final source?) when kept.source.id == source.id =>
      findRenumbered(kept.index, before: kept.source, after: source) == index,
    _ => false,
  };

  void _dropStyled() {
    _keptStyled?.subtitles.close();
    _keptStyled = null;
  }

  Future<void> _changeLook() async {
    if (_isStarted && areSubtitlesStyled) {
      await _loadSubtitles();
    }
  }

  void _keepTime() {
    final isRunning = state.value.phase == PlaybackPhase.playing && !state.value.isStalled && !isSeeking.value;
    clock.follow(position.value, pace: isRunning ? pace : 0);
  }

  /// The server takes minutes to find the subtitles in a large file. It carries on when we stop
  /// waiting for the answer, so asking again gets there.
  Future<T> _untilReady<T>(Future<T> Function() load, {required bool Function() isWanted}) async {
    for (var tries = 1; ; tries++) {
      final askedAt = _now();
      try {
        return await load();
      } on ServerUnreachable {
        final isBusy = _now().difference(askedAt) >= busyServerDelay;
        if (!isBusy || !isWanted() || tries >= subtitleTries) {
          rethrow;
        }
      }
    }
  }

  /// A line that was shown on time must not flicker because the player's clock runs in steps.
  void _showSubtitleAt(Duration current) {
    final ahead = _shownAt - current;
    _showSubtitle(ahead > Duration.zero && ahead < subtitleLookahead ? _shownAt : current);
  }

  /// Shows what belongs to a moment, and comes back by itself when the next line is due. The
  /// position is known only twice a second, which is too rarely for speech.
  void _showSubtitle([Duration? at]) {
    _subtitleTurn?.cancel();
    final offset = subtitleOffset.value;
    _shownAt = at ?? position.value;
    final moment = _shownAt + offset;
    final first = _subtitles?.at(moment);
    final second = _secondSubtitles?.at(moment);
    final secondWords = SubtitleWords.join([?second?.top, ?second?.main]);
    // The bottom belongs to the file then.
    subtitle.value = styledSubtitles.value == null
        ? SubtitleText(
            main: first?.main ?? SubtitleWords.empty,
            top: first?.top ?? SubtitleWords.empty,
            second: secondWords,
          )
        : SubtitleText(top: secondWords);

    if (_pgs case final PictureSubtitles pgs) {
      subtitlePictures.value = pgs.at(moment);
      if (pgs is PgsSubtitles) {
        unawaited(_readPgs(pgs));
      }
    }

    final changes = [
      _subtitles?.changeAfter(moment),
      _secondSubtitles?.changeAfter(moment),
      _pgs?.changeAfter(moment),
    ].nonNulls;
    if (changes.isEmpty || state.value.phase != PlaybackPhase.playing || state.value.isStalled || isSeeking.value) {
      return;
    }

    final next = changes.reduce((a, b) => a < b ? a : b) - offset;
    if (next - position.value < subtitleLookahead) {
      _subtitleTurn = Timer((next - _shownAt) * (1 / pace), () => _showSubtitle(next));
    }
  }

  /// Has the pictures ready for what comes next.
  Future<void> _readPgs(PgsSubtitles pgs) async {
    Duration moment() => _shownAt + subtitleOffset.value;
    try {
      while (await pgs.follow(moment()) && pgs == _pgs) {
        // While nothing changes on screen, the next change stays planned as it is.
        if (pgs.at(moment()) != subtitlePictures.value) {
          _showSubtitle(_shownAt);
        }
      }
    } on Exception catch (error, stack) {
      _logger.error('Subtitles lost', error, stack);
      if (pgs == _pgs) {
        _clearSubtitles();
        _notices.add(PlaybackNotice.subtitlesFailed);
      }
    }
  }

  /// How fast it plays while it does. Nobody can watch a broadcast faster than it comes in, and songs have no control for
  /// it.
  double get pace => state.value.isLive || (state.value.item?.isSong ?? false) ? 1 : state.value.speed;

  /// Players forget the speed with every new video, and some only take it while playing.
  Future<void> _applySpeed() async {
    final session = _session;
    final speed = pace;
    if (session == null || isPaused.value || speed == _sessionSpeed) {
      return;
    }

    _sessionSpeed = speed;
    var isObeyed = false;
    await _command((session) async => isObeyed = await session.setSpeed(speed));
    if (!isObeyed && session == _session && speed == pace) {
      _sessionSpeed = 1;
      _set(speed: 1);
      _notices.add(PlaybackNotice.speedRefused);
    }
  }

  /// Commands to a player that is going away fail harmlessly. Real trouble arrives as an event.
  /// Returns whether the player obeyed.
  Future<bool> _command(Future<void> Function(PlayerSession session) run) async {
    final session = _session;
    if (session == null) {
      return false;
    }

    try {
      await run(session);
      return true;
    } on PlayerException catch (error) {
      _logger.debug('Command ignored: $error');
      return false;
    }
  }

  /// Tells the server now, for a change that others see and that is not a change to playing itself.
  void report() => _isStarted ? _reportProgress() : unawaited(_reporter.withdraw());

  void _reportProgressWhenDue() {
    if (_now().difference(_reportedAt ?? _now()) >= progressReportInterval) {
      _reportProgress();
    }
  }

  void _reportProgress() {
    final plan = _plan;
    if (plan == null || !_isStarted) {
      return;
    }

    _reportedAt = _now();
    _isChoiceUntold = false;
    unawaited(_reporter.progress(_snapshot(plan)));
  }

  /// The server keeps the tracks that it hears of while something plays, and not those it was told at the start or the end.
  void _tellChoice() {
    _isChoiceUntold = true;
    _reportProgress();
  }

  PlaybackSnapshot _snapshot(PlaybackPlan plan, {bool isLeftEarly = false}) => PlaybackSnapshot(
    itemId: state.value.item!.id!,
    marks: _marks,
    entryId: _entryId,
    plan: plan,
    position: position.value,
    isPaused: isPaused.value,
    audioIndex: state.value.audioIndex,
    subtitleIndex: state.value.subtitleIndex,
    canSeek: canSeek,
    isLeftEarly: isLeftEarly,
    volume: volume.value,
  );

  /// Whether there is much left of a recording that was running when it was opened. Someone who had watched
  /// all of it before has still done so.
  bool _isEarly(PlayerSession? session) {
    final PlaybackState(:isGrowing, :isLive, :item) = state.value;
    if (!isGrowing || isLive || item!.isPlayed) {
      return false;
    }

    final isComplete = session is GrowingSession && session.isComplete;
    return !isComplete || position.value < session.reach! * watchedShare;
  }

  void _setStalled(bool isStalled) {
    if (isStalled != state.value.isStalled) {
      _set(isStalled: isStalled);
    }
  }

  void _set({
    BaseItemDto? item,
    MediaSourceInfo? source,
    PlaybackPhase? phase,
    bool? isStalled,
    int? audioIndex,
    int? Function()? subtitleIndex,
    int? Function()? secondSubtitleIndex,
    int? Function()? maxBitrate,
    CustomQuality? Function()? custom,
    bool? isAutomatic,
    double? speed,
    PlaybackPlan? plan,
    PlaybackProblem? problem,
  }) {
    final old = state.value;
    state.value = PlaybackState(
      phase: phase ?? old.phase,
      isStalled: isStalled ?? old.isStalled,
      item: item ?? old.item,
      source: source ?? old.source,
      audioIndex: audioIndex ?? old.audioIndex,
      subtitleIndex: subtitleIndex == null ? old.subtitleIndex : subtitleIndex(),
      secondSubtitleIndex: secondSubtitleIndex == null ? old.secondSubtitleIndex : secondSubtitleIndex(),
      maxBitrate: maxBitrate == null ? old.maxBitrate : maxBitrate(),
      custom: custom == null ? old.custom : custom(),
      isAutomatic: isAutomatic ?? old.isAutomatic,
      speed: speed ?? old.speed,
      method: plan == null ? old.method : plan.method,
      copy: plan == null ? old.copy : plan.copy,
      problem: problem,
    );
  }
}
