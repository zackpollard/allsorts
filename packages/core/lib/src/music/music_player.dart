import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../library/paged_list.dart';
import '../observable.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/queue_player.dart';
import '../ports.dart';
import '../realtime/server_events.dart';
import 'lyrics.dart';
import 'music.dart';
import 'music_facts.dart';
import 'music_query.dart';

/// Things worth a few words while the music goes on.
enum MusicNotice { queued, playsNext, nothingToPlay, failed, stopped }

/// What someone is listening to, and every way to start it. The playing itself is up to [QueuePlayer].
class MusicPlayer {
  MusicPlayer({
    required QueuePlayer player,
    required Music music,
    required Library library,
    required Stream<ServerEvent> events,
    required Logger logger,
    Random? random,
  }) : _player = player,
       _music = music,
       _library = library,
       _logger = logger,
       _random = random ?? Random() {
    _player.state.listen(_onPlayer);
    _player.state.listen((_) => _checkFailure());
    _player.playback.state.listen((_) => _checkFailure());
    _player.asked.listen((_) => isFetching.value = false);
    events.where((event) => event.type == SessionMessageType.userDataChanged).listen(_onUserData);
  }

  /// Songs before the chosen one that go into the queue with it, to go back to.
  static const _songsBefore = 50;
  static const _rememberedSongs = 100;

  final QueuePlayer _player;
  final Music _music;
  final Library _library;
  final Logger _logger;
  final Random _random;

  /// The song that is playing, paused or about to start. Null in silence and during videos.
  final song = Observable<BaseItemDto?>(null);

  /// The words of [song]. Null until they are here. A song without any says so in its `hasLyrics`.
  final lyrics = Observable<Lyrics?>(null);

  /// Goes up when music starts afresh, rather than moving on to the next song.
  final starts = Observable(0);

  final _notices = StreamController<MusicNotice>.broadcast(sync: true);
  Stream<MusicNotice> get notices => _notices.stream;

  /// Whether the songs that were asked for are still on their way.
  final isFetching = Observable(false);

  bool _isStopped = false;

  /// How often each song was marked here, because only the last time counts.
  final _marks = <String?, int>{};
  BaseItemDto? _item;
  String? _entryId;

  String? _lyricsId;

  /// The song whose lyrics turned out not to be there.
  String? _wordlessId;

  /// Songs played lately, the albums they are on and the folders they are in. The server names a song with its folder.
  final _heard = <String>{};

  PlaybackPhase get _phase => _player.playback.state.value.phase;

  /// Whether there is a sound, or will be in a moment.
  bool get isOn => song.value != null && _phase != PlaybackPhase.paused && !hasFailed;

  /// While the next song loads, the player still says how the one before ended.
  bool get hasFailed => switch (_player.state.value.phase) {
    QueuePhase.failed => true,
    QueuePhase.open => _phase == PlaybackPhase.failed,
    _ => false,
  };

  /// Plays an album, artist, genre, playlist or song as a whole.
  Future<void> play(BaseItemDto item, {bool isShuffled = false}) async {
    final songs = await _fetch(() => isShuffled ? _getShuffled(item) : _music.getSongs(item));
    if (songs != null) {
      final start = isShuffled ? _random.nextInt(songs.length) : 0;
      await _player.playAll(songs, start: start, isShuffled: isShuffled);
    }
  }

  /// What fits in the queue is mixed there, so that shuffling can be undone. From anything longer the server picks.
  Future<List<BaseItemDto>> _getShuffled(BaseItemDto item) async {
    if (item.type == BaseItemKind.musicAlbum || item.type == BaseItemKind.playlist) {
      final songs = await _music.getSongs(item);
      if (songs.length < queueLimit) {
        return songs;
      }
    }

    return _music.getSongs(item, isShuffled: true);
  }

  /// Plays songs that go with this one, or with this album, artist or genre.
  Future<void> playMix(BaseItemDto item) async {
    final songs = await _fetch(() => _music.getMix(item));
    if (songs != null) {
      await _player.playAll(songs);
    }
  }

  /// Plays a list that is all here, such as the tracks of an album.
  Future<void> playAll(List<BaseItemDto> songs, {int start = 0}) => _player.playAll(songs, start: start);

  /// Plays a long list from one song on. That song starts at once, the rest of the queue follows. Whoever else decides
  /// about playing gets all of it at once.
  Future<void> playFrom(PagedList<BaseItemDto> list, int index) async {
    if (list[index] == null && await _fetch(() => _load(list, from: index)) == null) {
      return;
    }

    var first = index;
    while (index - first < _songsBefore && list[first - 1] != null) {
      first--;
    }
    if (_player.director != null) {
      final songs = await _fetch(() => _loadAll(list, from: first));
      return songs == null ? null : _player.playAll(songs, start: index - first);
    }

    final songs = _collect(list, from: first);
    final started = _player.playAll(songs, start: index - first);
    await _fill(list, from: first + songs.length, limit: queueLimit - songs.length);
    await started;
  }

  /// Adds the songs from [from] on as they arrive, until something else plays or the queue is cleared. Waits for a
  /// server that is out of reach.
  Future<void> _fill(PagedList<BaseItemDto> list, {required int from, required int limit}) async {
    final queue = _player.queue;
    final request = _player.asked.value;
    final added = {...queue.state.value.entries};
    bool isWanted() {
      final QueueState(:entries, :current) = queue.state.value;
      return request == _player.asked.value && entries.any((entry) => entry != current && added.contains(entry));
    }

    final end = from + limit;
    var next = from;
    var losses = 0;
    while (next < min(end, list.total ?? end)) {
      await list.retry(next);
      if (!isWanted()) {
        return;
      }

      final songs = _collect(list, from: next, limit: end - next);
      if (songs.isNotEmpty) {
        added.addAll(queue.add(songs, isMixedIn: true));
        next += songs.length;
        losses = 0;
        continue;
      }

      if (list.failure is RequestRejected) {
        return;
      }

      await Future<void>.delayed(reconnectDelays[min(losses++, reconnectDelays.length - 1)]);
    }
  }

  /// The songs of a list in a random order, narrowed down as the list is.
  Future<void> playShuffled(MusicQuery query) async {
    final list = _music.list(query.copyWith(sort: MusicSort.random));
    final songs = await _fetch(() => _load(list, from: 0));
    if (songs != null) {
      await _player.playAll(songs, isShuffled: true);
    }
  }

  /// Adds to the end of the queue, or right after this song. Starts to play when nothing is.
  Future<void> addToQueue(BaseItemDto item, {bool isNext = false}) async {
    if (song.value == null) {
      return play(item);
    }

    final request = _player.asked.value;
    final songs = await _get(() => _music.getSongs(item));
    if (songs == null) {
      return;
    }

    if (song.value == null) {
      // The music came to its end, unless someone stopped it or started a video.
      return request == _player.asked.value ? _player.playAll(songs) : null;
    }

    isNext ? _player.queue.addNext(songs) : _player.queue.add(songs);
    _notices.add(isNext ? MusicNotice.playsNext : MusicNotice.queued);
  }

  /// Also tries again after a failure, because that is what someone who presses Play wants.
  Future<void> togglePause() => hasFailed ? _player.retry() : _player.togglePause();

  Future<void> unpause() => hasFailed ? _player.retry() : _player.unpause();

  /// For a song in the queue, or [song]. Shows at once, and is taken back when the server says no.
  Future<void> toggleFavorite([BaseItemDto? item]) async {
    final marked = item ?? song.value;
    if (marked == null) {
      return;
    }

    final mark = _marks.update(marked.id, (count) => count + 1, ifAbsent: () => 1);
    final isFavorite = !marked.isFavorite;
    _setUserData(marked.id, {'IsFavorite': isFavorite});
    try {
      await _library.setFavorite(marked.id!, isFavorite: isFavorite);
    } on Exception catch (error, stack) {
      _logger.error('Could not mark the song', error, stack);
      if (mark == _marks[marked.id]) {
        _setUserData(marked.id, {'IsFavorite': !isFavorite});
      }
      _notices.add(MusicNotice.failed);
    }
  }

  /// Whether the server only says that the songs heard here were played. That happens with every
  /// song, and no list has to be loaded again for it.
  bool isOwnEcho(ServerEvent event) {
    if (event.type != SessionMessageType.userDataChanged) {
      return false;
    }

    final changed = UserDataChangeInfo(event.fields).userDataList;
    return changed.isNotEmpty && changed.every((data) => _heard.contains(data.itemId));
  }

  Future<List<BaseItemDto>?> _fetch(Future<List<BaseItemDto>> Function() load) async {
    final request = _player.ask();
    isFetching.value = true;
    final songs = await _get(load);
    if (request != _player.asked.value) {
      return null;
    }

    isFetching.value = false;
    return songs;
  }

  /// Says so when there is nothing. Null then.
  Future<List<BaseItemDto>?> _get(Future<List<BaseItemDto>> Function() load) async {
    try {
      final songs = await load();
      if (songs.isNotEmpty) {
        return songs;
      }

      _notices.add(MusicNotice.nothingToPlay);
    } on Exception catch (error, stack) {
      _logger.error('Could not get the songs', error, stack);
      _notices.add(MusicNotice.failed);
    }
    return null;
  }

  /// The songs from [from] on, once the first of them is here.
  Future<List<BaseItemDto>> _load(PagedList<BaseItemDto> list, {required int from}) async {
    await list.retry(from);
    final songs = _collect(list, from: from);
    return songs.isEmpty && list.failure != null ? throw list.failure! : songs;
  }

  /// As many songs from [from] on as fit in the queue and can be had now.
  Future<List<BaseItemDto>> _loadAll(PagedList<BaseItemDto> list, {required int from}) async {
    var songs = _collect(list, from: from);
    for (var known = -1; known < songs.length && songs.length < queueLimit;) {
      known = songs.length;
      await list.retry(from + known);
      songs = _collect(list, from: from);
    }
    return songs;
  }

  /// The songs that are here, up to the first gap.
  List<BaseItemDto> _collect(PagedList<BaseItemDto> list, {required int from, int limit = queueLimit}) => [
    for (var i = from; i < from + limit && list[i] != null; i++) list[i]!,
  ];

  void _onPlayer(QueuePlayerState state) {
    final heard = (state.item?.isHeard ?? false) ? state.item : null;
    final queue = _player.queue.state.value;
    final entryId = heard == null ? null : queue.current?.id;
    // What was marked since is only on [song], so take the item over only when it is a new one.
    if (entryId == _entryId && identical(heard, _item)) {
      return;
    }

    final isFresh = heard != null && !queue.entries.any((entry) => entry.id == _entryId);
    _item = heard;
    _entryId = entryId;
    // How far someone is in an audiobook does matter to the lists.
    if (heard != null && heard.isSong) {
      _remember(heard);
    }
    song.value = heard != null && heard.id == _wordlessId ? _withoutLyrics(heard) : heard;
    if (isFresh) {
      starts.value++;
    }
    unawaited(_loadLyrics());
  }

  /// A song that is only passed over is no failure.
  void _checkFailure() {
    final wasStopped = _isStopped;
    _isStopped = song.value != null && hasFailed;
    if (_isStopped && !wasStopped) {
      _notices.add(MusicNotice.stopped);
    }
  }

  void _remember(BaseItemDto song) {
    for (final id in [?song.parentId, ?song.albumId, ?song.id]) {
      _heard
        ..remove(id)
        ..add(id);
    }
    while (_heard.length > _rememberedSongs) {
      _heard.remove(_heard.first);
    }
  }

  Future<void> _loadLyrics() async {
    final id = song.value?.id;
    if (id != _lyricsId) {
      _lyricsId = null;
      lyrics.value = null;
    }
    // Some lists do not say whether there are any, so a song is looked at again once it is known in full.
    if (id == null || id == _lyricsId || !(song.value?.hasLyrics ?? false)) {
      return;
    }

    _lyricsId = id;
    try {
      final loaded = await _music.getLyrics(id);
      if (id != _lyricsId) {
        return;
      }

      if (loaded != null) {
        lyrics.value = loaded;
        return;
      }

      _wordlessId = id;
    } on Exception catch (error, stack) {
      _logger.error('Lyrics failed', error, stack);
    }
    if (id == _lyricsId) {
      // Those that only got lost on the way are asked for again when the song comes up again.
      _lyricsId = null;
      song.value = _withoutLyrics(song.value!);
    }
  }

  static BaseItemDto _withoutLyrics(BaseItemDto song) => BaseItemDto({...song.json, 'HasLyrics': false});

  /// Marked on another device, or as an answer to what was marked here.
  void _onUserData(ServerEvent event) {
    for (final data in UserDataChangeInfo(event.fields).userDataList) {
      _setUserData(data.itemId, data.json);
    }
  }

  void _setUserData(String? id, Map<String, Object?> fields) {
    BaseItemDto mark(BaseItemDto item) => item.id != id
        ? item
        : BaseItemDto({
            ...item.json,
            'UserData': {...?item.userData?.json, ...fields},
          });

    if (song.value case final BaseItemDto current) {
      song.value = mark(current);
    }
    _player.queue.update(mark);
  }
}
