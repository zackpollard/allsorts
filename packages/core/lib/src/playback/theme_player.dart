import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../observable.dart';
import '../ports.dart';
import '../preferences.dart';
import 'capabilities.dart';
import 'player.dart';
import 'queue_player.dart';

typedef TimerFactory = Timer Function(Duration duration, void Function() onDone);

/// Plays the song or video that belongs to a title, softly, while someone reads about it.
///
/// It never plays over what someone chose: it does not start while the queue is busy, and gives the
/// player up at once when the queue wants it. Each theme plays once, and a video only where people may see one.
class ThemePlayer {
  ThemePlayer({
    required JellyfinClient client,
    required VideoPlayer player,
    required PlayerTurns turns,
    required PlaybackCapabilities Function() findCapabilities,
    required PersonPreferences person,
    required QueuePlayer queue,
    required Logger logger,
    TimerFactory newTimer = Timer.new,
  }) : _client = client,
       _player = player,
       _turns = turns,
       _findCapabilities = findCapabilities,
       _person = person,
       _queue = queue,
       _logger = logger,
       _settling = _Pause(newTimer),
       _fading = _Pause(newTimer) {
    queue.state.listen((_) => queue.isIdle ? null : unawaited(stop()));
    queue.isPictureHidden.listen((isHidden) => isHidden && _isVideo ? unawaited(stop()) : null);
  }

  static const _kinds = {
    BaseItemKind.movie,
    BaseItemKind.series,
    BaseItemKind.season,
    BaseItemKind.episode,
    BaseItemKind.boxSet,
    BaseItemKind.video,
    BaseItemKind.musicVideo,
    BaseItemKind.musicAlbum,
    BaseItemKind.musicArtist,
  };

  final JellyfinClient _client;
  final VideoPlayer _player;
  final PlayerTurns _turns;
  final PlaybackCapabilities Function() _findCapabilities;
  final PersonPreferences _person;
  final QueuePlayer _queue;
  final Logger _logger;
  final _Pause _settling;
  final _Pause _fading;

  /// Whether a theme video is there to be seen behind the page.
  final hasPicture = Observable(false);

  /// Every change of page takes a new number. Work that finds its number is old gives up.
  int _attempt = 0;
  int _fade = 0;

  /// The pages in front with their titles, each under the object it named itself by. One that is pulled aside shows the one
  /// below it as well, and the one that came last counts.
  final _pages = <Object, BaseItemDto>{};

  /// The title whose theme plays or has played. Its other pages do not start it again.
  String? _ownerId;
  PlayerSession? _session;

  /// Whether that is a video, also before anybody sees it.
  bool _isVideo = false;
  double _volume = 0;

  /// Plays the theme of [item], or goes on with the one it shares with the page before.
  Future<void> show(Object page, BaseItemDto item) async {
    if (!_isWanted) {
      return;
    }

    _pages
      ..remove(page)
      ..[page] = item;
    final attempt = ++_attempt;
    await _settling.wait(themeDelay);
    if (attempt != _attempt) {
      return;
    }

    final theme = await _find(item);
    if (attempt != _attempt || (theme != null && theme.ownerId == _ownerId)) {
      return;
    }

    _ownerId = null;
    await _fadeOut();
    if (attempt != _attempt || theme == null) {
      return;
    }

    for (final song in theme.items) {
      if (attempt != _attempt || await _play(song, attempt, ownerId: theme.ownerId)) {
        return;
      }
    }
  }

  /// Stops softly unless another page of the same title comes to the front.
  Future<void> leave(Object page) async {
    final wasLast = page == _pages.keys.lastOrNull;
    _pages.remove(page);
    if (!wasLast) {
      return;
    }

    if (_pages.entries.lastOrNull case MapEntry(key: final page, value: final item)) {
      return show(page, item);
    }

    final attempt = ++_attempt;
    await _settling.wait(themeGrace);
    if (attempt == _attempt) {
      _ownerId = null;
      await _fadeOut();
    }
  }

  /// Gives the player up at once.
  Future<void> stop() async {
    _attempt++;
    _settling.cancel();
    _fading.cancel();
    if (_session case final PlayerSession session) {
      await _close(session);
    }
  }

  bool get _isWanted => _person.hasThemeSongs.value || _person.hasThemeVideos.value;

  /// Returns null when there is nothing to play.
  Future<({String? ownerId, List<BaseItemDto> items})?> _find(BaseItemDto item) async {
    if (!_isWanted || !_queue.isIdle || !_kinds.contains(item.type)) {
      return null;
    }

    try {
      final found = await _client.library.getThemeMedia(
        itemId: item.id!,
        inheritFromParent: true,
        sortBy: [ItemSortBy.random],
      );
      final results = [
        if (_person.hasThemeVideos.value && !_queue.isPictureHidden.value) found.themeVideosResult,
        if (_person.hasThemeSongs.value) found.themeSongsResult,
      ];
      for (final result in results.nonNulls) {
        final items = [...result.items.where(_canPlay)];
        if (items.isNotEmpty) {
          return (ownerId: result.ownerId, items: items);
        }
      }
    } on Exception catch (error) {
      _logger.debug('No theme for the page: $error');
    }
    return null;
  }

  /// A theme is not worth making the server convert it.
  bool _canPlay(BaseItemDto item) {
    final source = item.mediaSources.firstOrNull;
    if (source == null) {
      return false;
    }

    final capabilities = _findCapabilities();
    final isVideo = item.mediaType == MediaType.video;
    final containers = {...isVideo ? capabilities.containers : capabilities.audioContainers};
    final video = {for (final support in capabilities.video) support.codec};
    return (source.container ?? '').split(',').any(containers.contains) &&
        source.mediaStreams.every(
          (stream) => switch (stream.type) {
            MediaStreamType.video => video.contains(stream.codec),
            MediaStreamType.audio => capabilities.soundCodecs.contains(stream.codec),
            _ => true,
          },
        );
  }

  Uri _uriOf(BaseItemDto item) {
    final source = item.mediaSources.first;
    final folder = item.mediaType == MediaType.video ? 'Videos' : 'Audio';
    return _client.resolveWithToken('/$folder/${item.id}/stream.${source.container!.split(',').first}', {
      'static': true,
      'mediaSourceId': source.id,
      'tag': source.eTag,
    });
  }

  /// The screen does not change its rate for each page.
  ExpectedPicture? _expectPicture(MediaSourceInfo source) =>
      source.videoStream == null ? null : (aspectRatio: source.aspectRatio, frameRate: null, mayScreenFollow: false);

  /// Returns whether it plays, or has nothing left to do because something else came first.
  Future<bool> _play(BaseItemDto item, int attempt, {required String? ownerId}) async {
    final isVideo = item.mediaType == MediaType.video;
    bool isStale() => attempt != _attempt || !_queue.isIdle || (isVideo && _queue.isPictureHidden.value);
    try {
      final session = await _turns.take(() async {
        if (isStale()) {
          return null;
        }

        final opened = await _player.open(_uriOf(item), picture: _expectPicture(item.mediaSources.first));
        if (!isStale()) {
          _ownerId = ownerId;
          _isVideo = isVideo;
          _volume = 0;
          return _session = opened;
        }

        await opened.close();
        return null;
      });
      if (session == null) {
        return true;
      }

      // One that the device interrupts is over as well, for by the time it could go on nobody expects it any more.
      session.events.listen((_) => unawaited(_close(session)));
      await session.prepare();
      await _applyVolume(session);
      if (_session == session) {
        await session.play();
      }
      if (_session == session) {
        hasPicture.value = isVideo;
        unawaited(_fadeTo(themeVolume));
      }
      return true;
    } on PlayerException catch (error) {
      _logger.debug('Theme did not play: $error');
      if (_session case final PlayerSession session) {
        await _close(session);
      }
      return attempt != _attempt;
    }
  }

  Future<void> _fadeOut() async {
    if (_session case final PlayerSession session) {
      await _fadeTo(0);
      await _close(session);
    }
  }

  Future<void> _fadeTo(double target) async {
    final fade = ++_fade;
    final session = _session;
    while (session != null && session == _session && fade == _fade && _volume != target) {
      _volume = _volume < target ? min(_volume + themeFadeStep, target) : max(_volume - themeFadeStep, target);
      await _applyVolume(session);
      await _fading.wait(themeFadePause);
    }
  }

  /// A player that cannot do this plays at the volume of the device.
  Future<void> _applyVolume(PlayerSession session) async {
    try {
      await session.setVolume(_volume * _queue.playback.volume.value.factor);
    } on PlayerException catch (error) {
      _logger.debug('Volume stays as it is: $error');
    }
  }

  Future<void> _close(PlayerSession session) async {
    if (session != _session) {
      return;
    }

    _session = null;
    _isVideo = false;
    hasPicture.value = false;
    await _turns.take(session.close);
    if (_session == null && _queue.isIdle) {
      _player.rest();
    }
  }
}

/// A wait that can be called off. Whoever waited then never goes on.
class _Pause {
  _Pause(this._newTimer);

  final TimerFactory _newTimer;
  Timer? _timer;

  Future<void> wait(Duration duration) {
    final done = Completer<void>();
    _timer?.cancel();
    _timer = _newTimer(duration, done.complete);
    return done.future;
  }

  void cancel() => _timer?.cancel();
}
