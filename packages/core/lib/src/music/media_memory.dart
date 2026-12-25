import 'dart:convert';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../playback/comeback.dart';
import '../playback/last_played.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/queue_player.dart';
import '../ports.dart';
import 'media_entry.dart';
import 'music_facts.dart';

/// The music or the audiobook that someone listened to last here.
class LastQueue {
  const LastQueue({required this.title, required this.left});

  /// What was on.
  final MediaTitle title;
  final Halfway left;

  bool get isBook => title.type == BaseItemKind.audioBook;

  bool get isSong => !isBook && !title.isVideo;
}

/// What someone may want to go on with, as the server told it last time.
class MediaRecents {
  const MediaRecents({
    this.hasSongs = false,
    this.hasFavorites = false,
    this.song,
    this.books = const [],
    this.lists = const [],
  });

  factory MediaRecents.fromJson(Map<String, Object?> json) => MediaRecents(
    hasSongs: json['hasSongs']! as bool,
    hasFavorites: json['hasFavorites']! as bool,
    song: json['song'] == null ? null : MediaTitle.fromJson(json['song']! as Map<String, Object?>),
    books: _readTitles(json['books']),
    lists: _readTitles(json['lists']),
  );

  /// Whether there is any song, and any that is a favourite.
  final bool hasSongs;
  final bool hasFavorites;

  /// The one heard last, here or elsewhere.
  final MediaTitle? song;
  final List<MediaTitle> books;

  /// Albums and playlists.
  final List<MediaTitle> lists;

  Map<String, Object?> toJson() => {
    'hasSongs': hasSongs,
    'hasFavorites': hasFavorites,
    'song': ?song?.toJson(),
    'books': [for (final title in books) title.toJson()],
    'lists': [for (final title in lists) title.toJson()],
  };
}

List<MediaTitle> _readTitles(Object? json) => [
  for (final title in json! as List<Object?>) MediaTitle.fromJson(title! as Map<String, Object?>),
];

/// What this device remembers of the listening of one person, so that they can go on before the server has said a word.
class MediaMemory {
  MediaMemory({
    required KeyValueStore store,
    required String accountId,
    required bool Function() isKnown,
    required bool Function() isUnnoted,
    required DateTime Function() now,
  }) : _store = store,
       _prefix = '$accountId/heard',
       _isKnown = isKnown,
       _isUnnoted = isUnnoted,
       _now = now;

  final KeyValueStore _store;
  final String _prefix;

  /// Whether the person is still on this device. If not, nothing of theirs may come back to it.
  final bool Function() _isKnown;

  /// Whether they want nothing to be noted for now.
  final bool Function() _isUnnoted;
  final DateTime Function() _now;

  /// Null when there is nothing to go on with.
  late final last = Observable<LastQueue?>(
    _read(
      'queue',
      (json) => switch (json) {
        {'title': final Map<String, Object?> title, 'left': final Map<String, Object?> left} => LastQueue(
          title: MediaTitle.fromJson(title),
          left: Halfway.fromJson(left),
        ),
        _ => null,
      },
    ),
  );

  /// What [last] was written from. Null when it is not from what plays now.
  ({List<QueueEntry> entries, int index, PlaybackPhase phase})? _noted;
  Duration _place = Duration.zero;

  /// Those started here, the last one first. The server only knows of the songs in them.
  List<MediaTitle> get playlists => _read('playlists', _readTitles) ?? const [];

  /// Null when the server was never asked.
  MediaRecents? get recents => _read('recents', (json) => MediaRecents.fromJson(json! as Map<String, Object?>));

  Future<void> keepRecents(MediaRecents recents) => _write('recents', recents.toJson());

  /// To be told whenever someone starts [playlist], or plays a song out of it.
  Future<void> notePlaylist(BaseItemDto playlist) async {
    if (_isUnnoted()) {
      return;
    }

    final others = playlists.where((other) => other.id != playlist.id).take(mediaRecentLimit - 1);
    await _write('playlists', [
      MediaTitle.of(playlist, playedAt: _now()).toJson(),
      for (final other in others) other.toJson(),
    ]);
  }

  /// Notes what [player] plays from now on, unless it is a video or not to be noted.
  void follow(QueuePlayer player) {
    void note(Object? _) => _note(player);
    player.playback.state.listen(note);
    player.playback.position.listen(note);
    player.queue.state.listen(note);
    player.lastPlayed.listen(_onStopped);
  }

  void _note(QueuePlayer player) {
    final item = player.state.value.item;
    final phase = player.playback.state.value.phase;
    final isHeard = (item?.isHeard ?? false) && (phase == PlaybackPhase.playing || phase == PlaybackPhase.paused);
    if (!isHeard) {
      return;
    }

    final QueueState(:entries, :index, :current) = player.queue.state.value;
    // The queue is at the next one already, and the player still tells of the one before.
    if (item!.id != current?.item.id) {
      return;
    }

    final place = player.playback.position.value;
    final noted = (entries: entries, index: index, phase: phase);
    if (noted == _noted && (place - _place).abs() < mediaPlaceInterval) {
      return;
    }

    final left = player.halfway;
    if (left == null) {
      _noted = null;
      return;
    }

    _noted = noted;
    _place = place;
    _keep(LastQueue(title: MediaTitle.of(item), left: left));
  }

  /// A queue that came to its end begins anew the next time. Nobody goes on with a book that is over.
  void _onStopped(LastPlayed? played) {
    final queue = last.value;
    if (played == null || queue == null || _noted == null) {
      return;
    }

    final LastPlayed(:item, :upNext, :position) = played;
    // The queue does not say that a video in it lost its picture on the way.
    if (!item.isHeard && item.id != queue.title.id) {
      return;
    }

    _noted = null;
    if (upNext == null && queue.isBook) {
      return _keep(null);
    }

    final Halfway(:itemIds, :index) = queue.left;
    // The other files of a film are not in there.
    final partId = itemIds.contains(upNext?.id) ? null : upNext?.id;
    // With repeat, the first one follows the last.
    final next = upNext == null ? 0 : max(0, itemIds.indexOf(upNext.id!, index));
    _keep(
      LastQueue(
        title: MediaTitle.of(upNext ?? item),
        left: Halfway(itemIds: itemIds, index: partId == null ? next : index, partId: partId, position: position),
      ),
    );
  }

  void _keep(LastQueue? queue) {
    last.value = queue;
    _write('queue', queue == null ? null : {'title': queue.title.toJson(), 'left': queue.left.toJson()});
  }

  Future<void> _write(String key, Object? json) async {
    if (_isKnown()) {
      await _store.write('$_prefix/$key', json == null ? null : jsonEncode(json));
    }
  }

  /// Null when there is nothing, or nothing that makes sense.
  T? _read<T>(String key, T? Function(Object? json) read) {
    final text = _store.read('$_prefix/$key');
    if (text == null) {
      return null;
    }

    try {
      return read(jsonDecode(text));
    } on Object {
      return null;
    }
  }
}
