import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../beforehand.dart';
import '../constants.dart';
import '../language/language_codes.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../music/loudness.dart';
import '../music/music_facts.dart';
import '../observable.dart';
import '../ports.dart';
import '../preferences.dart';
import 'chapters.dart';
import 'comeback.dart';
import 'connection.dart';
import 'custom_quality.dart';
import 'language_wishes.dart';
import 'last_played.dart';
import 'offers.dart';
import 'planner.dart';
import 'play_queue.dart';
import 'playback.dart';
import 'playback_director.dart';
import 'player.dart';
import 'quality.dart';
import 'sleep_timer.dart';
import 'still_watching.dart';
import 'track_memory.dart';
import 'video_extras.dart';
import 'viewing_settings.dart';

enum QueuePhase {
  idle,

  /// Fetching what the server knows about the next item.
  loading,

  /// Handed over to [Playback], which has phases of its own.
  open,

  /// One video is over and the next is announced.
  upNext,

  /// The item itself could not be fetched.
  failed,
}

/// The server says that this person may not play anything.
class PlaybackNotAllowed implements Exception {
  const PlaybackNotAllowed();
}

/// All that the server's answer about a title depends on. The tracks to start with follow the settings of the person.
typedef _TitleQuestion = ({String id, int revision, UserDto? person});

class QueuePlayerState {
  const QueuePlayerState({
    this.phase = QueuePhase.idle,
    this.item,
    this.failure,
    this.secondsLeft,
    this.isAskingToGoOn = false,
  });

  final QueuePhase phase;
  final BaseItemDto? item;
  final Exception? failure;

  /// Until the next one starts by itself. Null when it waits to be asked.
  final int? secondsLeft;

  /// Nobody may be watching any more, so the next one waits for an answer.
  final bool isAskingToGoOn;
}

/// Plays a queue on the device's one player: opens each item, moves on at its end,
/// and is what every remote controls, whether in the hand or on a phone.
///
/// Whoever hosts it calls [tick] about twice a second while it is not idle.
class QueuePlayer {
  QueuePlayer({
    required this.playback,
    required this.queue,
    required Library library,
    required VideoExtras extras,
    required Profile profile,
    required Connection connection,
    required DevicePreferences device,
    required PersonPreferences person,
    required Logger logger,
    DateTime Function()? now,
  }) : _library = library,
       _extras = extras,
       _profile = profile,
       _connection = connection,
       _device = device,
       _person = person,
       _logger = logger,
       _now = now ?? DateTime.now {
    playback.state.listen(_onPlayback);
    playback.releases.listen((_) => director == null && playback.isInterrupted ? unawaited(playback.play()) : null);
    queue.state.listen(_onQueue);
    isUnnoted.listen((_) => playback.report());
    person.loudness.listen((_) => unawaited(_applyLoudness()));
    playback.volume.value = PlaybackVolume(level: _ownLevel);
    playback.state.listen((_) => _noteOutage());
    state.listen((_) => _noteOutage());
    _stopListening = [
      device.musicQuality.listen((_) => unawaited(_onMusicQuality())),
      device.musicQualityCostly.listen((_) => unawaited(_onMusicQuality())),
      connection.listen(() => unawaited(_onLine())),
      playback.lineSpeed.listen((speed) => speed == null ? null : connection.learnSpeed(speed)),
    ];
  }

  final Playback playback;
  final PlayQueue queue;
  final Library _library;
  final VideoExtras _extras;
  final Profile _profile;
  final Connection _connection;
  final DevicePreferences _device;
  final PersonPreferences _person;
  final Logger _logger;
  final DateTime Function() _now;

  /// The settings and the network of the device outlive the person, and would keep everything of theirs in memory.
  late final List<void Function()> _stopListening;

  final state = Observable(const QueuePlayerState());
  QueueState _reported = const QueueState();

  /// Whether nothing of what plays is noted, neither on the server nor in this app.
  Observable<bool> get isUnnoted => playback.isUnnoted;

  /// Whether nobody may see a picture for now, see [hidePicture].
  final isPictureHidden = Observable(false);

  /// What someone could say yes to right now, such as passing over the intro. That is [acceptOffer].
  final offer = Observable<Offer?>(null);

  /// What was on when playing last stopped.
  final lastPlayed = Observable<LastPlayed?>(null);

  /// What someone chose with [setLevel]. A level that a phone sets ends with what plays, because whoever has only the
  /// TV's own remote could not undo it.
  late int _ownLevel = _device.volume.value.clamp(0, PlaybackVolume.highest);
  Timer? _volumeRest;

  /// Of the version that plays.
  final chapters = Observable<List<Chapter>>(const []);

  /// The one that plays. Null where there are none.
  Chapter? get chapter {
    final all = chapters.value;
    return all.isEmpty ? null : all[max(0, all.indexAt(playback.position.value))];
  }

  /// The intro, the credits and so on, as far as this person wants to hear of them.
  final parts = Observable<List<Segment>>(const []);
  late final _offers = OfferWatch(_person);
  late final sleep = SleepTimer(now: _now);
  late final _stillWatching = StillWatching(limit: () => _person.stillWatching.value, now: _now);

  /// See [prepare].
  late final _titles = Beforehand<_TitleQuestion, BaseItemDto>(now: _now);
  late final _leadingUp = Beforehand<String, List<BaseItemDto>>(now: _now);

  /// Every request to play takes a new number. Work that finds its number is old gives up.
  int _attempt = 0;

  /// Goes up with everything someone asks to play, and when they stop. Whoever has to look something up first takes a
  /// number with [ask], and plays only while nobody has asked for anything since.
  final asked = Observable(0);
  bool _isClosed = false;

  /// Opens the entry once more, just as it was asked for.
  late Future<void> Function({required bool isPaused}) _openAgain;

  /// Whether what goes with the video was asked for. That waits until the video itself plays.
  bool _hasExtras = false;

  /// The server went away while this was meant to play.
  ({QueueEntry entry, DateTime since})? _outage;
  DateTime? _askedAt;
  bool _isAsking = false;

  /// Entries that only lead up to the film. One that cannot be played is no reason to stop.
  Set<String> _introIds = const {};

  /// What someone chose by hand since they asked for something to play, and in which series that was last. It goes for
  /// all that follows, also where nothing is kept for another day.
  ({SeriesTracks tracks, String? seriesId}) _chosen = _nothingChosen;
  static const _nothingChosen = (tracks: SeriesTracks(), seriesId: null);

  /// Picked for the film, which has to wait for its intros.
  TrackChoice _tracksAfterIntros = const TrackChoice();
  Duration _countdown = Duration.zero;
  DateTime? _countedAt;

  /// What just ended while the next one is announced.
  QueueEntry? _ended;

  /// The first episode in the queue, as long as the ones before it have not been looked for.
  String? _earliestId;

  /// The film that an entry belongs to, itself included, once the queue has all parts of it.
  final _films = <String, QueueEntry>{};

  /// Someone took up the offer of the next episode, so it needs no announcement.
  bool _isNextChosen = false;

  /// Set while the app is out of sight, where the device takes the player away. Completes with whether it is back
  /// soon enough for music to go on.
  Completer<bool>? _hidden;
  DateTime? _hiddenAt;

  /// When someone last saw the app, whatever has gone on or begun since. Null while someone does.
  DateTime? _seenUntil;

  /// Whether going out of sight cut the music off.
  bool _isMusicCut = false;
  int _brokenSongs = 0;

  /// The song that the player goes on with by itself, and what its volume was worked out from.
  ({QueueEntry entry, double volume, Loudness loudness})? _expected;

  bool get isIdle => state.value.phase == QueuePhase.idle;

  bool get hasVideo => !isIdle && !(state.value.item?.isHeard ?? false);

  /// Nothing is open any more to pause or to move around in.
  bool get _isOver => state.value.phase == QueuePhase.upNext || hasFailed;

  /// While the next one loads, the player still says how the one before ended.
  bool get hasFailed => switch (state.value.phase) {
    QueuePhase.failed => true,
    QueuePhase.open => playback.state.value.phase == PlaybackPhase.failed,
    _ => false,
  };

  /// Whether there is a [director], for whoever has to know when that changes.
  final isDirected = Observable(false);

  /// Whether the server is out of reach, and what stopped for that goes on by itself once it is back.
  final awaitsServer = Observable(false);

  /// Who decides about playing while it is not the viewer alone. Null when it is.
  PlaybackDirector? get director => queue.director;

  set director(PlaybackDirector? director) {
    queue.director = director;
    isDirected.value = director != null;
    if (director != null) {
      unawaited(playback.setSpeed(1));
      return;
    }

    // What ended or broke in the meantime was theirs to deal with.
    _onPlayback(playback.state.value);
  }

  int ask() {
    sleep.forgetPast();
    _endVisit();
    return ++asked.value;
  }

  /// Plays an item, followed by whatever belongs after it, such as later episodes.
  Future<void> play(BaseItemDto item, {Duration from = Duration.zero, TrackChoice tracks = const TrackChoice()}) async {
    final request = ask();
    if (director != null) {
      final following = await _getFollowing(item);
      return request == asked.value ? playAll([item, ...following], from: from, tracks: tracks) : null;
    }

    _stillWatching.touch();
    _chosen = _nothingChosen;
    _rememberTracks(item, _findVersion(item, tracks.sourceId), tracks);
    queue.replace([item]);
    final entry = queue.state.value.current;
    _earliestId = entry?.id;
    final started = _open(from: from, tracks: tracks, isFirst: true);
    unawaited(_addEpisodeBefore(entry!));
    final following = await _getFollowing(item);
    if (following.isNotEmpty && queue.state.value.entries.contains(entry)) {
      queue.add(following);
    }
    await started;
  }

  /// For someone who is about to [play] this: asks the server now what it would have to be asked then. That costs it
  /// little and changes nothing there. What no longer fits by then is asked again.
  Future<void> prepare(BaseItemDto item, {Duration from = Duration.zero, TrackChoice tracks = const TrackChoice()}) {
    if (from == Duration.zero && _hasIntros(item)) {
      _leadingUp.ask(item.id!, () => _extras.getIntros(item.id!)).ignore();
    }
    return _prepare(item, tracks: tracks);
  }

  Future<void> _prepare(BaseItemDto item, {TrackChoice tracks = const TrackChoice(), PlaybackState? previous}) async {
    if (item.isHeard || item.type == BaseItemKind.tvChannel) {
      return;
    }

    try {
      // The server first has to hear how far the last video was watched.
      await playback.reported;
      final found = await _titles.ask(_describe(item.id!), () => _library.getItem(item.id!));
      if (await _getKnownLimit(isMusic: false) case final BitrateLimit limit) {
        _askHowToPlay(found, limit: limit, tracks: tracks, previous: previous);
      }
    } on Exception catch (error) {
      _logger.debug('Nothing prepared: $error');
    }
  }

  _TitleQuestion _describe(String id) => (id: id, revision: _library.revision.value, person: _profile.user.value);

  void _askHowToPlay(
    BaseItemDto item, {
    required BitrateLimit limit,
    required TrackChoice tracks,
    PlaybackState? previous,
  }) => playback.askBeforehand(
    item,
    tracks: _findTracks(item, picked: tracks, previous: previous),
    maxBitrate: limit.chosen,
    measuredBitrate: limit.measured,
    custom: limit.custom,
  );

  /// Where to go on in a video that was left at [place]. The others in a group are already where they want to be.
  Duration getResumePoint(BaseItemDto item, Duration place) {
    final stepBack = Duration(seconds: _person.resumeStepBack.value);
    if (place == Duration.zero || director != null || item.isHeard) {
      return place;
    }

    // From the very beginning a film would start with its trailers.
    const earliest = Duration(seconds: 1);
    return place - stepBack < earliest ? earliest : place - stepBack;
  }

  /// What comes with [item] is only listened to where that is.
  static List<BaseItemDto> _likewise(BaseItemDto item, List<BaseItemDto> others) =>
      item.isSoundAlone ? [for (final other in others) other.asSound] : others;

  Future<List<BaseItemDto>> _getFollowing(BaseItemDto item) async {
    try {
      return _likewise(item, await _library.getFollowing(item));
    } on Exception catch (error, stack) {
      _logger.error('Could not find out what comes next', error, stack);
      return const [];
    }
  }

  /// Without [from], an audiobook goes on where it was left.
  Future<void> playAll(
    List<BaseItemDto> items, {
    int start = 0,
    FilmParts? parts,
    Duration? from,
    TrackChoice tracks = const TrackChoice(),
    bool isShuffled = false,
  }) async {
    if (items.isEmpty) {
      return;
    }

    ask();
    if (director case final PlaybackDirector director) {
      return director.play(items, start: start, from: from ?? Duration.zero, tracks: tracks, isShuffled: isShuffled);
    }

    _stillWatching.touch();
    _chosen = _nothingChosen;
    queue.replace(items, start: start, isShuffled: isShuffled);
    if (parts != null) {
      _goToPart(parts);
    }
    await _open(from: from, tracks: tracks, isFirst: true);
  }

  /// Opens what the queue is at, and waits there to be started.
  Future<void> openPaused({required Duration from, TrackChoice tracks = const TrackChoice()}) =>
      _open(from: from, tracks: tracks, isPaused: true);

  /// What someone could go on with another day. Null for what cannot wait, is not theirs alone or is not to be noted
  /// anywhere, and for what only leads up to a film.
  Halfway? get halfway {
    final PlaybackState(:phase, :source, :audioIndex, :subtitleIndex, :secondSubtitleIndex, :isLive) =
        playback.state.value;
    final QueueState(:entries, :current) = queue.state.value;
    final isOn = state.value.phase == QueuePhase.open && phase != PlaybackPhase.ended && phase != PlaybackPhase.failed;
    if (current == null || !isOn || isLive || director != null || isUnnoted.value || _isIntro(current)) {
      return null;
    }

    final films = [
      ...{for (final entry in entries) _films[entry.id] ?? entry},
    ];
    final film = _films[current.id] ?? current;
    return Halfway(
      itemIds: [for (final film in films) film.item.id!],
      index: films.indexOf(film),
      partId: current == film ? null : current.item.id,
      position: playback.position.value,
      tracks: TrackChoice(
        sourceId: source?.id,
        audioIndex: audioIndex,
        subtitleIndex: subtitleIndex ?? noSubtitles,
        secondSubtitleIndex: secondSubtitleIndex,
      ),
    );
  }

  /// Lines up again what was left, and waits for someone to go on. Nothing when it is gone from the server.
  Future<void> bringBack(Halfway left) async {
    final request = ask();
    final Halfway(:itemIds, :index, :partId, :position, :tracks) = left;
    final id = itemIds[index];
    final (item, others, parts) = await (
      // By itself, because the server lists no second version of a film.
      _titles.ask(_describe(id), () => _library.getItem(id)),
      _library.getItems([...itemIds.where((other) => other != id)]),
      partId == null ? Future.value(const <BaseItemDto>[]) : _extras.getParts(id),
    ).wait;
    final isGone = partId != null && !parts.any((part) => part.id == partId);
    if (request != asked.value || isGone) {
      return;
    }

    final known = {id: item, for (final other in others) other.id!: other};
    // The same title may be in there more than once.
    final start = itemIds.take(index).where(known.containsKey).length;
    queue.replace([for (final id in itemIds) ?known[id]], start: start);
    if (partId != null) {
      _goToPart((files: parts, start: parts.indexWhere((part) => part.id == partId)));
    }
    await openPaused(from: position, tracks: tracks);
  }

  /// Whoever comes back to a film sees where they left it, rather than black. A [director] and a channel start by
  /// themselves where the others are.
  Future<void> showAgain() async {
    if (hasVideo && director == null && !playback.state.value.isLive) {
      await playback.showAgain();
    }
  }

  // Screens and remotes press these rather than [playback]'s own, so there is one place that knows
  // what the viewer asked for.

  /// Goes on with whatever waits: a video that is paused, the next episode, or what failed.
  Future<void> unpause() async {
    if (state.value.phase == QueuePhase.upNext) {
      return next();
    }

    if (hasFailed) {
      // It would open paused after a press on pause since.
      await playback.play();
      return retry();
    }

    await (director?.unpause() ?? playback.play());
  }

  /// The next episode then waits to be asked.
  Future<void> pause() async {
    if (state.value.phase == QueuePhase.upNext) {
      final QueuePlayerState(:item, :isAskingToGoOn) = state.value;
      state.value = QueuePlayerState(phase: QueuePhase.upNext, item: item, isAskingToGoOn: isAskingToGoOn);
      return;
    }

    await (director?.pause() ?? playback.pause());
  }

  Future<void> togglePause() {
    if (_isOver) {
      return unpause();
    }

    if (director == null) {
      return playback.togglePause();
    }

    return playback.state.value.phase == PlaybackPhase.playing ? pause() : unpause();
  }

  /// A group cannot be told to go to a place in a broadcast.
  bool get canSeek => playback.canSeek && !(director != null && playback.state.value.isLive);

  Future<void> seekTo(Duration position) {
    _offers.jump(from: playback.position.value, to: position);
    return director?.seekTo(position) ?? playback.seekTo(position);
  }

  Future<void> seekBy(Duration offset) => seekTo(playback.position.value + offset);

  /// Goes to what is broadcast now.
  Future<void> catchUp() async {
    if (director != null && playback.state.value.isLive) {
      // For everyone, so that they still see the same.
      return goTo(queue.state.value.current);
    }

    if (!playback.canSeek) {
      // Tuning in again is the only way there.
      return retry();
    }

    await (director?.seekTo(playback.reach.value) ?? playback.catchUp());
    await unpause();
  }

  Future<void> next() {
    if (state.value.isAskingToGoOn) {
      _stillWatching.touch();
    }
    return goTo(queue.state.value.after);
  }

  /// Goes back to the start first, like every music player.
  Future<void> previous() async {
    final QueueState(:before, :current) = queue.state.value;
    if (before != null && playback.position.value <= restartLimit) {
      return goTo(before);
    }

    await (_isOver ? goTo(current) : seekTo(Duration.zero));
  }

  Future<void> goTo(QueueEntry? entry) async {
    if (director case final PlaybackDirector director when entry != null) {
      return director.goTo(entry);
    }

    final isAfterIntros = _isIntro(queue.state.value.current) && !_isIntro(entry);
    if (!queue.goTo(entry)) {
      return;
    }

    if (isAfterIntros) {
      // They have had their turn, so that Previous and repeat do not bring them back.
      _introIds.forEach(queue.remove);
      _introIds = const {};
    }
    unawaited(_addEpisodeBefore(entry!));
    await (isAfterIntros ? _open(tracks: _tracksAfterIntros) : _open(from: null, previous: playback.state.value));
  }

  /// Goes on in another version of the same item, such as the one in 4K.
  Future<void> selectVersion(String sourceId) async {
    final playing = playback.state.value;
    final version = playing.item?.mediaSources.where((source) => source.id == sourceId).firstOrNull;
    if (version != null && sourceId != playing.source?.id) {
      await _open(
        from: playback.position.value,
        tracks: carryTracks(previous: playing, next: version),
      );
    }
  }

  Future<void> selectAudio(int index) {
    final selected = playback.selectAudio(index);
    _rememberPlaying(TrackChoice(audioIndex: index));
    return selected;
  }

  /// Null turns subtitles off.
  Future<void> selectSubtitle(int? index) {
    final selected = playback.selectSubtitle(index);
    _rememberSubtitles();
    return selected;
  }

  Future<void> selectSecondSubtitle(int? index) {
    final selected = playback.selectSecondSubtitle(index);
    _rememberSubtitles();
    return selected;
  }

  void _rememberSubtitles() {
    final PlaybackState(:subtitleIndex, :secondSubtitleIndex) = playback.state.value;
    _rememberPlaying(
      TrackChoice(subtitleIndex: subtitleIndex ?? noSubtitles, secondSubtitleIndex: secondSubtitleIndex),
    );
  }

  void _rememberPlaying(TrackChoice chosen) {
    final PlaybackState(:item, :source) = playback.state.value;
    if (item != null) {
      _rememberTracks(item, source, chosen);
    }
  }

  /// Keeps for what follows, and for the whole series, what someone chose by hand. What merely happened to be on is
  /// nobody's wish.
  void _rememberTracks(BaseItemDto item, MediaSourceInfo? source, TrackChoice chosen) {
    final audio = _profile.isAudioRemembered.value ? chosen.audioIndex : null;
    final subtitle = _profile.areSubtitlesRemembered.value ? chosen.subtitleIndex : null;
    if (source == null || (audio == null && subtitle == null)) {
      return;
    }

    SeriesTracks change(SeriesTracks tracks) {
      final changed = audio == null ? tracks : tracks.withAudio(audio, source);
      return subtitle == null ? changed : changed.withSubtitles(subtitle, source, second: chosen.secondSubtitleIndex);
    }

    final seriesId = item.seriesId;
    _chosen = (tracks: change(_findChosen(item)), seriesId: seriesId);
    if (seriesId != null && !isUnnoted.value) {
      _person.rememberTracks(seriesId, change(_person.tracksOfSeries(seriesId)));
    }
  }

  SeriesTracks _tracksOfSeries(BaseItemDto item) => switch (item.seriesId) {
    final String id => _person.tracksOfSeries(id),
    null => const SeriesTracks(),
  };

  /// All that was chosen by hand and goes for [item]. What was chosen for its series counts more than what was chosen
  /// just now in something else.
  SeriesTracks _findChosen(BaseItemDto item) {
    final ofSeries = _tracksOfSeries(item);
    return item.seriesId == _chosen.seriesId ? _chosen.tracks.or(ofSeries) : ofSeries.or(_chosen.tracks);
  }

  /// The audio and subtitles for one version of a video as chosen for its series, as far as the person's settings say
  /// so. Null for what the server decides.
  TrackChoice recallTracks(BaseItemDto item, MediaSourceInfo source) => _recall(_tracksOfSeries(item), source);

  TrackChoice _recall(SeriesTracks chosen, MediaSourceInfo source) {
    final TrackChoice(:audioIndex, :subtitleIndex, :secondSubtitleIndex) = chosen.findIn(source);
    final areSubtitlesKept = _profile.areSubtitlesRemembered.value;
    return TrackChoice(
      audioIndex: _profile.isAudioRemembered.value ? audioIndex : null,
      subtitleIndex: areSubtitlesKept ? subtitleIndex : null,
      secondSubtitleIndex: areSubtitlesKept ? secondSubtitleIndex : null,
    );
  }

  /// The audio to start with where nobody chose any. Null for what the server decides, which may be what someone chose
  /// for this video before. A copy on this device has only one.
  int? findSound(BaseItemDto item, MediaSourceInfo source) {
    final isKept = _profile.isAudioRemembered.value && item.userData?.lastPlayedDate != null;
    return playback.findCopiedSound(item, source) ??
        (isKept ? null : playback.findSound(source, wished: findWishedSound(source, wishes: _audioWishes)));
  }

  /// The same for subtitles, which can depend on the audio that is [heard].
  int? findSubtitles(BaseItemDto item, MediaSourceInfo source, {required int? heard}) {
    final isKept = _profile.areSubtitlesRemembered.value && item.userData?.lastPlayedDate != null;
    final hasOthers = _audioWishes.length > 1 || _subtitleWishes.length > 1;
    return isKept || !hasOthers
        ? null
        : findWishedSubtitles(
            source,
            wishes: _subtitleWishes,
            mode: SubtitleChoice.of(_profile.subtitleMode.value),
            heard: heard ?? source.defaultAudioStreamIndex,
          );
  }

  /// Holds from now on, wherever this device is now. Null goes back to how it was before anyone chose. What someone has put
  /// together is there for them the next time as well.
  Future<void> setQuality(Quality? quality) async {
    if (_isHeard) {
      final setting = _connection.musicQuality;
      setting.value = quality ?? setting.initial;
      return;
    }

    final attempt = _attempt;
    keepCustom(quality);
    final setting = await _connection.getQuality();
    setting.value = quality ?? setting.initial;
    _instead = null;
    final limit = await _getLimit(isMusic: false);
    if (attempt == _attempt && !isIdle) {
      await playback.setMaxBitrate(
        limit.chosen,
        measuredBitrate: limit.measured,
        automaticBitrate: limit.automatic,
        custom: limit.custom,
      );
    }
  }

  /// Has what somebody put together there for them the next time, and tried again if it was too slow for the server before.
  void keepCustom(Quality? quality) {
    if (quality?.custom case final CustomQuality custom) {
      _person.customQuality.value = custom;
      playback.tryCodecAgain(custom.codec);
    }
  }

  /// Has the server send what is on in [quality], although it is on this device as well. That goes for this time only: the
  /// next title plays from here again if it can, and so does this one with null: see [Playback.fileHere].
  Future<void> playFromServer(Quality? quality) async {
    final here = quality == null ? playback.fileHere?.id : null;
    if (here != null && here != playback.state.value.source?.id) {
      return selectVersion(here);
    }

    final attempt = _attempt;
    keepCustom(quality);
    _instead = quality;
    final limit = quality == null ? null : await _getLimit(isMusic: _isHeard);
    if (attempt == _attempt && !isIdle) {
      await playback.playFromServer(limit);
    }
  }

  /// See [playFromServer].
  Quality? _instead;

  /// The ways someone can choose from for this video. Empty when there is only one. The broadcast itself cannot be
  /// paused, so of that the server always makes something.
  List<Delivery> get deliveries {
    final policy = _profile.policy;
    final isFile = !playback.state.value.isGrowing;
    final helped = [
      if (isFile && policy?.enablePlaybackRemuxing != false) Delivery.repackaged,
      if (policy?.enableVideoPlaybackTranscoding != false) Delivery.converted,
    ];
    return [if (isFile && helped.isNotEmpty) Delivery.original, ...helped];
  }

  /// Null has it played in the best way again.
  Future<void> selectDelivery(Delivery? delivery) => playback.selectDelivery(delivery);

  /// A [director] keeps everyone at the same place, and so at the same speed. A broadcast comes in no faster.
  bool get canSetSpeed => director == null && !playback.state.value.isLive;

  Future<void> setSpeed(double speed) async => canSetSpeed ? await playback.setSpeed(speed) : null;

  void setPictureShape(PictureShape shape) {
    _device.pictureShape.value = shape;
    playback.setPictureShape(shape);
  }

  /// Passes over what [offer] names.
  Future<void> acceptOffer() async {
    switch (offer.value) {
      case SkipOffer(:final segment):
        await _pass(segment);
      case NextOffer():
        _isNextChosen = true;
        await playback.finish();
      case SleepOffer():
        sleep.extend();
        offer.value = null;
      case null:
        break;
    }
  }

  void dismissOffer() {
    if (offer.value case final Offer current) {
      current is SleepOffer ? sleep.hideWarning() : _offers.dismiss(current);
      offer.value = null;
    }
  }

  /// Whether something plays, or is about to.
  bool get isMoving => switch ((state.value.phase, playback.state.value.phase)) {
    (QueuePhase.loading, _) => true,
    (QueuePhase.open, PlaybackPhase.loading || PlaybackPhase.playing) => true,
    _ => false,
  };

  /// Tells that someone is there. Call it for every key they press, here or on a phone.
  void noteActivity() => _stillWatching.touch();

  Future<void> retry() async {
    final canGoOn = state.value.phase == QueuePhase.open && playback.state.value.source != null;
    if (!canGoOn) {
      // A group says when to go on.
      return _openAgain(isPaused: director != null || playback.isPaused.value);
    }

    await playback.retry();
  }

  bool get _isCutOff =>
      state.value.failure is ServerUnreachable ||
      (state.value.phase == QueuePhase.open && playback.state.value.problem == PlaybackProblem.serverUnreachable);

  void _noteOutage() {
    final entry = queue.state.value.current;
    if (entry == null || !_isCutOff) {
      awaitsServer.value = false;
      return;
    }

    final now = _now();
    final outage = _outage?.entry == entry ? _outage! : (entry: entry, since: now);
    _outage = outage;
    awaitsServer.value = now.difference(outage.since) <= outageLimit;
  }

  /// Nobody says when an outage is over, so this asks now and then, and goes on as soon as it is.
  Future<void> _followOutage() async {
    _noteOutage();
    if (!awaitsServer.value || _isAsking || _hidden != null) {
      return;
    }

    final entry = queue.state.value.current;
    final now = _now();
    if (_askedAt != null && now.difference(_askedAt!) < outageCheckInterval) {
      return;
    }

    _isAsking = true;
    _askedAt = now;
    final isBack = await _connection.isReady();
    _isAsking = false;
    if (isBack && _isCutOff && _hidden == null && entry == queue.state.value.current) {
      await retry();
    }
  }

  Future<void> stop() {
    ask();
    return _end();
  }

  /// How loud everything here plays from now on, also after the next start.
  void setLevel(int level) {
    _ownLevel = level.clamp(0, PlaybackVolume.highest);
    _turnVolume(PlaybackVolume(level: _ownLevel));
  }

  /// Until playing stops, or [setLevel].
  void toggleMute() {
    final PlaybackVolume(:level, :isMuted) = playback.volume.value;
    _turnVolume(PlaybackVolume(level: level, isMuted: !isMuted));
  }

  void _turnVolume(PlaybackVolume next) {
    unawaited(playback.turnVolume(next));
    _volumeRest?.cancel();
    _volumeRest = Timer(volumeRest, () {
      _device.volume.value = _ownLevel;
      unawaited(playback.setVolume(playback.volume.value));
    });
  }

  Future<void> _end() async {
    _volumeRest?.cancel();
    _device.volume.value = _ownLevel;
    lastPlayed.value = _findLastPlayed() ?? lastPlayed.value;
    sleep.forgetPast();
    _attempt++;
    offer.value = null;
    chapters.value = const [];
    parts.value = const [];
    state.value = const QueuePlayerState();
    queue.clear();
    _films.clear();
    await playback.stop();
    playback.volume.value = PlaybackVolume(level: _ownLevel);
    if (isIdle) {
      playback.rest();
    }
  }

  LastPlayed? _findLastPlayed() {
    final QueueState(:current, :after, :index, :entries) = queue.state.value;
    if (current == null || isIdle || isUnnoted.value) {
      return null;
    }

    // While the next one loads, the player still says how the one before ended.
    final isOpen = state.value.phase == QueuePhase.open;
    final PlaybackState(:phase, :duration) = playback.state.value;
    final position = isOpen ? playback.position.value : Duration.zero;
    final isWatched = duration > Duration.zero && position >= duration * watchedShare;
    final isFinished =
        state.value.phase == QueuePhase.upNext || (isOpen && (phase == PlaybackPhase.ended || isWatched));
    return LastPlayed(
      item: current.item,
      upNext: isFinished ? after?.item : current.item,
      position: isFinished ? after?.item.resumePosition ?? Duration.zero : position,
      played: {for (final entry in entries.take(index + 1)) entry.item.id!},
    );
  }

  /// For when this person is no longer the one here. What they asked for just before stays silent too.
  Future<void> close() {
    _isClosed = true;
    for (final stopListening in _stopListening) {
      stopListening();
    }
    return stop();
  }

  /// Nobody sees the app any longer. What plays may go on.
  void leave() => _seenUntil ??= _now();

  /// After a long time it is as if the app had started again, for whoever comes back and for whoever asks for something
  /// from elsewhere. What was left halfway still goes on as it was.
  void _endVisit() {
    if (_seenUntil case final DateTime left when isIdle && _now().difference(left) >= visitLimit) {
      isUnnoted.value = false;
    }
  }

  /// The TV takes the player away from hidden apps, so give it back in good order.
  Future<void> suspend() async {
    leave();
    if (_hidden == null) {
      _hidden = Completer();
      _hiddenAt = _now();
      _isMusicCut = _isMusicOn;
    }
    await playback.suspend();
    if (_hidden != null) {
      playback.rest();
    }
  }

  /// The app has the player back: someone sees it again, or only music goes on.
  void resume({bool isSeen = true}) {
    // The TV may have stopped our clock as well, so the time away is not on it.
    _countedAt = _now();
    if (isSeen) {
      _endVisit();
      _seenUntil = null;
    }
    if (_hidden case final Completer<bool> hidden) {
      final isSoon = _now().difference(_hiddenAt!) < musicReturnLimit;
      _hidden = null;
      hidden.complete(isSoon);
      if (_isMusicCut && isSoon) {
        unawaited(playback.play());
      }
    }
  }

  /// Nobody may see a picture from now on, such as in a car that drives. The sound of what plays goes on where it is, and
  /// all that follows is only listened to as well, until [showPicture].
  void hidePicture() => _turnPicture(isHidden: true);

  /// The picture of what plays comes back where its sound is by now. What was begun for its sound alone stays that.
  void showPicture() => _turnPicture(isHidden: false);

  void _turnPicture({required bool isHidden}) {
    if (isHidden == isPictureHidden.value) {
      return;
    }

    isPictureHidden.value = isHidden;
    if (!(queue.state.value.current?.item.isHeard ?? true)) {
      _changeClothes();
    }
  }

  /// Whether what was begun for its sound alone has a picture that somebody may see now.
  bool get canWatch => !isPictureHidden.value && (state.value.item?.isSoundAlone ?? false);

  /// Goes on with that picture, and so does all that follows.
  void watch() {
    if (canWatch) {
      queue.update((item) => item.asVideo);
      _changeClothes();
    }
  }

  /// See [_dress].
  void _changeClothes() {
    final QueuePlayerState(:phase, :item, :failure, :secondsLeft, :isAskingToGoOn) = state.value;
    if (item == null) {
      return;
    }

    if (phase != QueuePhase.failed && playback.state.value.phase == PlaybackPhase.stopped) {
      return unawaited(_openAgain(isPaused: playback.isPaused.value));
    }

    if (phase == QueuePhase.upNext && isPictureHidden.value && secondsLeft != null) {
      // Nobody sees what is announced.
      return unawaited(next());
    }

    // The parts that a title names itself are only looked for where there is something to see.
    _hasExtras = isPictureHidden.value && _hasExtras;
    final turned = isPictureHidden.value ? item.asSound : item.asVideo;
    state.value = QueuePlayerState(
      phase: phase,
      item: turned,
      failure: failure,
      secondsLeft: secondsLeft,
      isAskingToGoOn: isAskingToGoOn,
    );
    unawaited(playback.turnInto(turned, findLimit: () => _getLimit(isMusic: turned.isHeard)));
  }

  /// How a title of the queue is played for now.
  BaseItemDto _dress(BaseItemDto item) => isPictureHidden.value ? item.asSound : item;

  Future<void> _onMusicQuality() async {
    if (!_isHeard) {
      return;
    }

    final attempt = _attempt;
    // The line is not tried out while a song comes in along it.
    final limit = await _getKnownLimit(isMusic: true) ?? _noLimit;
    if (attempt == _attempt) {
      await playback.adaptTo(limit);
    }
  }

  /// The device goes out another way now, such as after it left the house. Nobody has to notice: a video changes its
  /// quality with the line, and a song plays to its end as it is.
  Future<void> _onLine() async {
    _askedAt = null;
    final QueuePlayerState(:item) = state.value;
    if (item == null) {
      return;
    }

    final attempt = _attempt;
    playback.changeLine(() => _getLimit(isMusic: item.isHeard));
    final limit = item.isHeard ? null : await _getKnownLimit(isMusic: false);
    if (limit != null && attempt == _attempt) {
      await playback.adaptTo(limit);
    }
  }

  Future<BitrateLimit> _getLimit({required bool isMusic}) async => isMusic && !_hasMusicLimit
      ? _noLimit
      : _allow(
          await _connection.getLimit(isMusic: isMusic, instead: _instead),
          isMusic: isMusic,
        );

  /// See [Connection.getKnownLimit].
  Future<BitrateLimit?> _getKnownLimit({required bool isMusic}) async =>
      switch (await _connection.getKnownLimit(isMusic: isMusic)) {
        final BitrateLimit limit => _allow(limit, isMusic: isMusic),
        null => null,
      };

  /// Nobody whom the server converts nothing for gets a limit that they did not choose, because it refuses all that is above
  /// it.
  BitrateLimit _allow(BitrateLimit limit, {required bool isMusic}) {
    final isOwn = limit.automatic != null || limit.custom != null;
    final isAsItIs = _profile.policy?.enableVideoPlaybackTranscoding == false && isOwn;
    return (isMusic ? _hasMusicLimit : !isAsItIs) ? limit : _noLimit;
  }

  /// That of music belongs to the device, so someone else may have chosen it.
  bool get _hasMusicLimit => _profile.policy?.enableAudioPlaybackTranscoding ?? true;

  static const BitrateLimit _noLimit = (chosen: null, measured: null, automatic: null, custom: null);

  bool get _isMusicOn {
    final phase = playback.state.value.phase;
    // A call that hides the app takes the sound first.
    final isOn =
        phase == PlaybackPhase.playing ||
        (phase == PlaybackPhase.loading && !playback.isPaused.value) ||
        playback.isBrieflyInterrupted;
    return isOn && state.value.phase == QueuePhase.open && _isHeard;
  }

  bool get _isHeard => state.value.item?.isHeard ?? false;

  Future<void> _applyLoudness() async {
    if (state.value.item case final BaseItemDto item) {
      await playback.setLoudness(volumeOf(item, _person.loudness.value));
    }
  }

  Future<void> tick() async {
    if (sleep.takeDue()) {
      return stop();
    }

    _count();
    await playback.tick();
    _followOffers();
    _followSong();
    _followSubtitles();
    unawaited(_followOutage());
  }

  /// Since when the video has run without a hitch, and the version that was seen to run well.
  DateTime? _calmSince;
  String? _calmVersion;

  /// Once a video runs well, the server gets the subtitles ready that this person usually reads.
  void _followSubtitles() {
    final PlaybackState(:phase, :isStalled, :source) = playback.state.value;
    final isCalm = phase == PlaybackPhase.playing && !isStalled;
    final since = _calmSince = isCalm ? _calmSince ?? _now() : null;
    if (since == null || _calmVersion == source?.id || _now().difference(since) < subtitleRestraint) {
      return;
    }

    _calmVersion = source?.id;
    final mode = SubtitleChoice.of(_profile.subtitleMode.value);
    if (mode != SubtitleChoice.none) {
      unawaited(
        playback.expectSubtitles(
          isUsual: (stream) => mode == SubtitleChoice.onlyForced
              ? stream.isForced ?? false
              : _subtitleWishes.contains(shortLanguage(stream.language)),
        ),
      );
    }
  }

  /// Tells the player which song comes next, as soon as this one is nearly over.
  void _followSong() {
    final QueueState(:next) = queue.state.value;
    final PlaybackState(:phase, :duration) = playback.state.value;
    // Nobody knows when a song ends whose length is missing or turns out to be wrong.
    final isNearEnd = duration > Duration.zero && (duration - playback.position.value).abs() <= songLookahead;
    final isDue =
        playback.isGapless &&
        _isHeard &&
        next != null &&
        next.item.type == BaseItemKind.audio &&
        director == null &&
        !_isStoppingAfterThis &&
        phase == PlaybackPhase.playing &&
        isNearEnd;
    final expected = isDue
        ? (entry: next, volume: playback.volume.value.factor, loudness: _person.loudness.value)
        : null;
    if (expected == _expected) {
      return;
    }

    // At once, because it may take long to find out about another one, or fail.
    if (_expected != null && expected?.entry != _expected?.entry) {
      unawaited(playback.expect(null));
    }
    _expected = expected;
    if (expected != null) {
      unawaited(_expect(expected.entry.item));
    }
  }

  Future<void> _expect(BaseItemDto song) async {
    try {
      final found = await _titles.ask(_describe(song.id!), () => _library.getItem(song.id!));
      final limit = await _getLimit(isMusic: found.isHeard);
      if (_expected?.entry.item == song) {
        await playback.expect(
          found,
          tracks: _findTracks(found, picked: const TrackChoice(), previous: playback.state.value),
          maxBitrate: limit.chosen,
          measuredBitrate: limit.measured,
          loudness: volumeOf(found, _person.loudness.value),
        );
      }
    } on Exception catch (error) {
      _logger.debug('The next song will not come without a gap: $error');
    }
  }

  /// Without [from], a file of an audiobook goes on where it was left. Anything else starts at its beginning.
  Future<void> _open({
    Duration? from = Duration.zero,
    TrackChoice tracks = const TrackChoice(),
    PlaybackState? previous,
    bool isFirst = false,
    bool isPaused = false,
  }) async {
    if (_isClosed) {
      return;
    }

    final attempt = ++_attempt;
    final entry = queue.state.value.current!;
    final chosen = _dress(entry.item);
    _openAgain = ({required isPaused}) =>
        _open(from: from, tracks: tracks, previous: previous, isFirst: isFirst, isPaused: isPaused);
    _hasExtras = false;
    _isNextChosen = false;
    _instead = null;
    _expected = null;
    _offers.begin();
    offer.value = null;
    chapters.value = const [];
    parts.value = const [];
    state.value = QueuePlayerState(phase: QueuePhase.loading, item: chosen);
    // The previous item must not run on, or even end, while the next one loads.
    final stopped = playback.stop();
    if (isPaused) {
      unawaited(playback.pause());
    }
    if (_profile.policy?.enableMediaPlayback == false) {
      // The server itself does not check this.
      state.value = QueuePlayerState(phase: QueuePhase.failed, item: chosen, failure: const PlaybackNotAllowed());
      return;
    }

    final intros = isFirst && (from ?? Duration.zero) == Duration.zero ? _getIntros(chosen) : null;
    final place = _connection.place;
    final limits = playback.isHere(chosen.id!) ? null : _getLimit(isMusic: chosen.isHeard);
    // What is known of the title is nearly always still true, so both questions go out together.
    if (limits != null) {
      unawaited(
        limits.then((limit) {
          if (attempt == _attempt) {
            _askHowToPlay(chosen, limit: limit, tracks: tracks, previous: previous);
          }
        }),
      );
    }
    try {
      final known = await _titles.take(_describe(chosen.id!), () => _library.getItem(chosen.id!));
      // Whoever chose a track chose it among those that the server has.
      final found = tracks.hasTrack ? known : playback.describeHere(known);
      // The server names a film that is recorded again after its file, so the name it was chosen by stays.
      final named = found.type == BaseItemKind.recording ? BaseItemDto({...found.json, 'Name': ?chosen.name}) : found;
      final item = _likewise(chosen, [named]).single;
      final limit = await limits;
      final leadingUp = await intros;
      await stopped;
      await playback.closed;
      final isMusicExpected = await _hidden?.future ?? true;
      if (attempt != _attempt) {
        return;
      }

      if (leadingUp != null && leadingUp.isNotEmpty) {
        return await _playIntros(leadingUp, tracks: tracks);
      }

      state.value = QueuePlayerState(phase: QueuePhase.open, item: item);
      unawaited(_addParts(entry, item));
      final isAgain = previous?.phase == PlaybackPhase.ended && previous?.item?.id == item.id;
      final wasLeft = item.type == BaseItemKind.audioBook && !isAgain;
      await _applyLoudness();
      if (attempt != _attempt) {
        return;
      }

      if (item.isHeard && !isMusicExpected) {
        await playback.pause();
      }
      playback.setPictureShape(_device.pictureShape.value);
      await playback.start(
        item,
        from: from ?? (wasLeft ? item.resumePosition : Duration.zero),
        tracks: _findTracks(item, picked: tracks, previous: previous),
        maxBitrate: limit?.chosen,
        measuredBitrate: limit?.measured,
        automaticBitrate: limit?.automatic,
        custom: limit?.custom,
        findLimit: limits == null || place != _connection.place ? () => _getLimit(isMusic: item.isHeard) : null,
        entryId: entry.id,
        areTracksChosen: tracks.isAny,
      );
    } on Exception catch (error, stack) {
      if (attempt != _attempt) {
        return;
      }

      _logger.error('Could not open the item', error, stack);
      if (_isIntro(entry)) {
        return next();
      }

      if (error is RequestRejected && _passOver()) {
        return;
      }

      state.value = QueuePlayerState(phase: QueuePhase.failed, item: chosen, failure: error);
    }
  }

  /// What was picked for this video comes first, then what was chosen by hand for its series or what came before it, then
  /// what the last video had, and in the end what the server has least work with.
  TrackChoice _findTracks(BaseItemDto item, {required TrackChoice picked, PlaybackState? previous}) {
    final other = previous == null ? picked : _carryTracks(previous, item);
    final source = _findVersion(item, other.sourceId);
    if (source == null) {
      return other;
    }

    final recalled = previous == null ? recallTracks(item, source) : _recall(_findChosen(item), source);
    final hasSubtitle = picked.subtitleIndex == null && recalled.subtitleIndex != null;
    final audioIndex =
        picked.audioIndex ??
        recalled.audioIndex ??
        playback.findCopiedSound(item, source) ??
        other.audioIndex ??
        findSound(item, source);
    return TrackChoice(
      sourceId: source.id,
      audioIndex: audioIndex,
      subtitleIndex: hasSubtitle
          ? recalled.subtitleIndex
          : other.subtitleIndex ?? findSubtitles(item, source, heard: audioIndex),
      secondSubtitleIndex: hasSubtitle ? recalled.secondSubtitleIndex : other.secondSubtitleIndex,
    );
  }

  MediaSourceInfo? _findVersion(BaseItemDto item, [String? sourceId]) =>
      item.mediaSources.where((source) => source.id == sourceId).firstOrNull ??
      playback.findVersion(item) ??
      findOwnVersion(item);

  /// What was chosen for the last video goes for this one too, as far as the person's settings say so. What was only
  /// on because the language they want was missing does not.
  TrackChoice _carryTracks(PlaybackState previous, BaseItemDto item) {
    final next = findSameVersion(previous.source, item) ?? _findVersion(item);
    final source = previous.source;
    if (source == null || next == null) {
      return const TrackChoice();
    }

    final isMissedNoMore =
        isBetterServed(_audioWishes, before: source.audioStreams, after: next.audioStreams) ||
        isBetterServed(_subtitleWishes, before: source.subtitleStreams, after: next.subtitleStreams);
    return carryTracks(
      previous: previous,
      next: next,
      isAudioKept: _profile.isAudioRemembered.value && !isMissedNoMore,
      areSubtitlesKept: _profile.areSubtitlesRemembered.value && !isMissedNoMore,
    );
  }

  List<String> get _audioWishes =>
      listWishes(_profile.audioLanguage.value, others: _person.otherAudioLanguages.map((language) => language.value));

  List<String> get _subtitleWishes => listWishes(
    _profile.subtitleLanguage.value,
    others: _person.otherSubtitleLanguages.map((language) => language.value),
  );

  Future<List<BaseItemDto>>? _getIntros(BaseItemDto item) =>
      _hasIntros(item) ? _leadingUp.take(item.id!, () => _extras.getIntros(item.id!)) : null;

  bool _hasIntros(BaseItemDto item) {
    final isWanted = _person.isCinemaModeOn.value && !queue.isAdopted && !item.isHeard;
    return isWanted && (item.type == BaseItemKind.movie || item.type == BaseItemKind.episode);
  }

  Future<void> _playIntros(List<BaseItemDto> intros, {required TrackChoice tracks}) {
    final added = queue.addBefore(intros);
    _introIds = {for (final entry in added) entry.id};
    _tracksAfterIntros = tracks;
    queue.goTo(added.first);
    return _open();
  }

  bool _isIntro(QueueEntry? entry) => _introIds.contains(entry?.id);

  /// Lets Previous go back further than where someone started.
  Future<void> _addEpisodeBefore(QueueEntry entry) async {
    if (entry.id != _earliestId || entry.item.type != BaseItemKind.episode || entry.item.seriesId == null) {
      return;
    }

    _earliestId = null;
    final before = _likewise(entry.item, await _extras.getEpisodeBefore(entry.item));
    if (before.isNotEmpty && queue.state.value.entries.contains(entry)) {
      _earliestId = queue.addFirst(before).first.id;
    }
  }

  Future<void> _addParts(QueueEntry entry, BaseItemDto item) async {
    if ((item.partCount ?? 1) < 2 || queue.isAdopted || _films.containsKey(entry.id)) {
      return;
    }

    _films[entry.id] = entry;
    final parts = _likewise(entry.item, await _extras.getParts(item.id!));
    if (parts.isNotEmpty && queue.state.value.current == entry) {
      _lineUpParts(entry, parts);
    } else {
      _films.remove(entry.id);
    }
  }

  /// Returns the new entries. The [film] has to be the current one.
  List<QueueEntry> _lineUpParts(QueueEntry film, List<BaseItemDto> parts) {
    final added = queue.addNext(parts);
    _films.addAll({
      for (final entry in [film, ...added]) entry.id: film,
    });
    return added;
  }

  void _goToPart(FilmParts parts) {
    final film = queue.state.value.current!;
    queue.goTo(_lineUpParts(film, _likewise(film.item, parts.files))[parts.start]);
  }

  Future<void> _loadExtras() async {
    if (_hasExtras) {
      return;
    }

    _hasExtras = true;
    final attempt = _attempt;
    final source = playback.state.value.source;
    final (segments, _) = await (_getSegments(source), _loadChapters()).wait;
    if (attempt == _attempt && source?.id == playback.state.value.source?.id) {
      final known = {for (final segment in segments) segment.type};
      _offers.begin([...segments, ..._getNamedParts().where((part) => !known.contains(part.type))]);
      parts.value = [
        for (final part in _offers.segments)
          if (_person.segmentAction(part.type).value != SegmentAction.none) part,
      ];
    }
  }

  /// Audiobooks have an opening and an end as well, but nobody is asked about those.
  List<Segment> _getNamedParts() {
    final PlaybackState(:item, :duration) = playback.state.value;
    final isEpisode = item?.type == BaseItemKind.episode;
    return _isHeard ? const [] : findNamedParts(chapters.value, duration: duration, isEpisode: isEpisode);
  }

  Future<void> _loadChapters() async {
    final attempt = _attempt;
    final PlaybackState(:item, :source, :isGrowing) = playback.state.value;
    if (item == null || source == null || isGrowing) {
      return;
    }

    final found = await _extras.getChapters(item, source);
    if (attempt == _attempt) {
      chapters.value = found;
    }
  }

  Future<List<Segment>> _getSegments(MediaSourceInfo? source) async {
    final types = [
      for (final type in PersonPreferences.segmentTypes)
        if (_person.segmentAction(type).value != SegmentAction.none) type,
    ];
    final hasSegments = source?.hasSegments ?? false;
    return hasSegments && types.isNotEmpty ? _extras.getSegments(source!.id!, types: types) : const [];
  }

  void _followOffers() {
    final playing = playback.state.value;
    final isMoving = playing.phase == PlaybackPhase.playing;
    final isOpen = state.value.phase == QueuePhase.open && (isMoving || playing.phase == PlaybackPhase.paused);
    final secondsToSleep = sleep.secondsToWarn;
    if (isOpen && secondsToSleep != null) {
      offer.value = SleepOffer(secondsLeft: secondsToSleep);
      return;
    }

    if (!isOpen || playing.isLive) {
      offer.value = null;
      return;
    }

    final (offer: found, :skipped) = _offers.follow(
      playback.position.value,
      duration: playing.duration,
      isEpisode: playing.item?.type == BaseItemKind.episode,
      next: _findNextOffer(playing),
      isShared: director != null,
    );
    final isNextNews = found is NextOffer && offer.value is! NextOffer;
    offer.value = found;
    if (isNextNews) {
      _prepareNext();
    }
    if (skipped != null) {
      unawaited(_pass(skipped));
    }
  }

  void _prepareNext() {
    if (queue.state.value.next case final QueueEntry next) {
      unawaited(_prepare(_dress(next.item), previous: playback.state.value));
    }
  }

  NextOffer? _findNextOffer(PlaybackState playing) {
    final next = queue.state.value.next;
    final isOther = next != null && next != queue.state.value.current && !_films.containsKey(next.id);
    if (!isOther || !_person.isNextOffered.value) {
      return null;
    }

    final left = playing.duration - playback.position.value;
    return NextOffer(next.item, secondsLeft: _isMovingOnAlone ? max(0, (left.inMilliseconds / 1000).ceil()) : null);
  }

  /// Whether the next episode starts without being asked for.
  bool get _isMovingOnAlone =>
      !_isStoppingAfterThis && (director != null || (_profile.isAutoplayOn.value && !_stillWatching.isDue));

  /// A film goes on after its trailers, and with its second half after the first.
  bool get _isStoppingAfterThis {
    final QueueState(:current, :next) = queue.state.value;
    final isPart = next != null && (_isIntro(current) || _films.containsKey(next.id));
    return sleep.isAfterThis && !isPart;
  }

  Future<void> _pass(Segment segment) {
    final isClosing = segment.isLastOf(playback.state.value.duration);
    return isClosing ? playback.finish() : seekTo(segment.end);
  }

  void _onPlayback(PlaybackState playing) {
    if (state.value.phase != QueuePhase.open) {
      return;
    }

    switch (playing.phase) {
      case PlaybackPhase.ended:
        _onEnded();
      case PlaybackPhase.playing || PlaybackPhase.paused:
        _brokenSongs = 0;
        _outage = null;
        unawaited(_loadExtras());
      case PlaybackPhase.failed when _isIntro(queue.state.value.current):
        unawaited(next());
      case PlaybackPhase.failed
          when playing.problem != PlaybackProblem.serverUnreachable && playing.problem != PlaybackProblem.noPlayer:
        _passOver();
      case _:
    }
  }

  /// One song that cannot be played does not end the music. Several in a row do. A [director] may
  /// have others who can play it. An episode is not passed over, because the next one would tell how it ends.
  bool _passOver() {
    final after = queue.state.value.after;
    final isSong = _isHeard && !(state.value.item?.isSoundAlone ?? false);
    if (director != null || !isSong || after == null || ++_brokenSongs >= brokenSongLimit) {
      return false;
    }

    unawaited(goTo(after));
    return true;
  }

  /// Remotes on other devices show how the queue plays, so tell them when that changes.
  void _onQueue(QueueState queue) {
    final isSameEntry = queue.current != null && queue.current?.id == _reported.current?.id;
    // The server answers some reports with what it now knows about the item. Reporting that would go on for ever.
    final isNews = !queue.isLike(_reported);
    _reported = queue;
    if (isSameEntry && isNews && state.value.phase == QueuePhase.open) {
      playback.report();
    }

    // The announced one may be taken out of the queue.
    final isOver = queue.current == _ended && queue.after == null;
    if (state.value.phase == QueuePhase.upNext && isOver) {
      unawaited(_end());
    }
  }

  void _onEnded() {
    final next = queue.state.value.next;
    final wasOffered = offer.value is NextOffer;
    offer.value = null;
    if (_isStoppingAfterThis && !_isNextChosen) {
      return unawaited(stop());
    }

    if (director case final PlaybackDirector director) {
      return unawaited(director.onEnded());
    }

    if (next == null) {
      unawaited(_end());
      return;
    }

    final isAutomatic = _isMovingOnAlone;
    final following = _dress(next.item);
    if (following.isSoundAlone && following.type == BaseItemKind.episode && !_profile.isAutoplayOn.value) {
      // Nobody sees a question. Play goes on with that one.
      return unawaited(stop());
    }

    if (!_isAnnounced(following) || _isNextChosen || (wasOffered && isAutomatic)) {
      unawaited(goTo(next));
      return;
    }

    _ended = queue.state.value.current;
    _countdown = upNextCountdown;
    _countedAt = _now();
    state.value = QueuePlayerState(
      phase: QueuePhase.upNext,
      item: state.value.item,
      secondsLeft: isAutomatic ? _countdown.inSeconds : null,
      isAskingToGoOn: _profile.isAutoplayOn.value && !isAutomatic,
    );
    _prepareNext();
  }

  /// Episodes are worth a pause, where someone can see what is announced. Songs, and the parts of one film, run on.
  bool _isAnnounced(BaseItemDto next) =>
      next.type == BaseItemKind.episode && !next.isHeard && queue.state.value.repeat != RepeatMode.repeatOne;

  void _count() {
    if (state.value.phase != QueuePhase.upNext || state.value.secondsLeft == null) {
      return;
    }

    final now = _now();
    if (_hidden == null) {
      _countdown -= now.difference(_countedAt!);
    }
    _countedAt = now;
    if (_countdown <= Duration.zero) {
      unawaited(next());
      return;
    }

    final seconds = (_countdown.inMilliseconds / 1000).ceil();
    if (seconds != state.value.secondsLeft) {
      state.value = QueuePlayerState(phase: QueuePhase.upNext, item: state.value.item, secondsLeft: seconds);
    }
  }
}
