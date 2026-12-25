import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/reading_facts.dart';
import '../constants.dart';
import '../library/artwork.dart';
import '../library/item_facts.dart';
import '../playback/play_queue.dart';
import 'music_facts.dart';

/// What the app itself says in a [MediaTree], apart from the names that come from the server. Whoever shows the tree
/// says it in the language of the person, and may draw a sign for it.
enum MediaWord {
  // The four places at the top.
  home,
  library,
  books,
  watch,

  // Places below them.
  onDevice,
  playlists,
  albums,
  artists,
  genres,
  favorites,
  films,
  series,
  videos,
  channels,
  recordings,

  // Headings.
  recent,
  songs,
  begun,
  allBooks,
  lastPlayed,
  allPlaylists,
  leftHalfway,
  nextUp,
  favoriteChannels,
  allChannels,
  recordingNow,

  /// A heading, and an entry that plays what is around it in no order.
  shuffle,

  // Entries that play.
  everything,
  mix,
  goOn,
  inOrder,
  fromStart,
}

/// Why there is nothing to show or to play. Each is a sentence for someone who has no hand free.
enum MediaProblem {
  /// Nobody is signed in, or the server has ended it.
  signedOut,
  serverAway,

  /// The place is empty, or gone from the server.
  nothingHere,

  /// Nothing goes by the name that someone said.
  nothingFound,

  /// The server says no, or something that makes no sense.
  failed,
}

class MediaException implements Exception {
  const MediaException(this.problem);

  final MediaProblem problem;

  @override
  String toString() => 'Media: ${problem.name}';
}

/// One line or tile of a [MediaTree].
class MediaEntry {
  MediaEntry({
    required this.id,
    required String title,
    String detail = '',
    this.word,
    this.picture,
    this.heading,
    this.opens = false,
    this.isTile = false,
    this.progress,
  }) : title = _shorten(title),
       detail = _shorten(detail);

  /// Its name in [MediaTree.open] or [MediaTree.play]. Good for as long as what it stands for is on the server.
  final String id;
  final String title;
  final String detail;

  /// Set where [title] is ours.
  final MediaWord? word;

  /// Where on the server its picture is.
  final Artwork? picture;

  /// What stands above it and all that follow with the same one.
  final String? heading;

  /// Whether it holds other entries. Otherwise it plays.
  final bool opens;

  /// Whether it is shown for its picture, rather than as a line of a list.
  final bool isTile;

  /// How far someone is in a book, from 0 to 1. Null where that means nothing.
  final double? progress;

  /// Lists that take too many bytes come to a car cut off, without a word.
  static String _shorten(String text) => text.runes.length <= mediaTextLimit
      ? text
      : '${String.fromCharCodes(text.runes.take(mediaTextLimit - 1)).trimRight()}…';

  @override
  bool operator ==(Object other) => other is MediaEntry && other._facts == _facts;

  @override
  int get hashCode => _facts.hashCode;

  Object get _facts => (id, title, detail, word, picture, heading, opens, isTile, progress);

  @override
  String toString() => '$id "$title"';
}

/// What to play when someone chose an entry or said something: these titles, from this one on, in this way.
class MediaPlay {
  const MediaPlay(this.items, {this.start = 0, this.parts, this.from, this.isShuffled = false});

  /// No more than fit in the queue. Of a longer list that has an order, those around [start].
  final List<BaseItemDto> items;
  final int start;

  /// For a film in several files that is not to begin with its first one.
  final FilmParts? parts;

  /// Where in the first one to begin. Null leaves it to the player, which goes on in an audiobook where it was left.
  final Duration? from;

  /// Whether the queue mixes them. They come in their own order where they have one, so that this can be undone.
  final bool isShuffled;
}

/// What is known of an album, a song and so on without asking the server. A file of an audiobook goes by the name of
/// the book.
class MediaTitle {
  const MediaTitle({
    required this.id,
    required this.type,
    required this.name,
    this.detail = '',
    this.sortName,
    this.picture,
    this.playedAt,
    this.progress,
  });

  MediaTitle.of(BaseItemDto item, {this.playedAt, double? progress})
    : id = item.id!,
      type = item.type!,
      name = _nameOf(item),
      detail = _describe(item),
      sortName = item.type == BaseItemKind.tvChannel ? item.name : item.sortName,
      picture = item.poster,
      progress = progress ?? (shownKinds.contains(item.type) ? item.progress : null);

  /// The album of a song.
  MediaTitle.albumOf(BaseItemDto song)
    : id = song.albumId!,
      type = BaseItemKind.musicAlbum,
      name = song.album ?? '',
      detail = song.albumArtist ?? song.artistLine,
      sortName = null,
      picture = song.poster,
      playedAt = song.userData?.lastPlayedDate,
      progress = null;

  factory MediaTitle.fromJson(Map<String, Object?> json) => MediaTitle(
    id: json['id']! as String,
    type: BaseItemKind(json['type']! as String),
    name: json['name']! as String,
    detail: json['detail'] as String? ?? '',
    picture: switch (json) {
      {'pictureOf': final String itemId, 'picture': final String tag} => Artwork(
        itemId: itemId,
        type: ImageType.primary,
        tag: tag,
      ),
      _ => null,
    },
    playedAt: DateTime.tryParse(json['playedAt'] as String? ?? ''),
    progress: json['progress'] as double?,
  );

  final String id;
  final BaseItemKind type;
  final String name;

  /// Whose it is.
  final String detail;

  /// What it goes by in a list. Null where nobody asked for it.
  final String? sortName;
  final Artwork? picture;
  final DateTime? playedAt;

  /// How far someone is in a book, from 0 to 1.
  final double? progress;

  /// Whether it has a picture that moves, of which only the sound is played.
  bool get isVideo => shownKinds.contains(type);

  /// People look for the series, and find the episode below it.
  static String _nameOf(BaseItemDto item) => switch (item.type) {
    BaseItemKind.episode => item.seriesName ?? item.name ?? '',
    BaseItemKind.tvChannel => [?item.channelNumber, ?item.name].join('  '),
    _ => item.wholeName ?? item.name ?? '',
  };

  static String _describe(BaseItemDto item) => switch (item.type) {
    BaseItemKind.episode when item.seriesName != null => describeEpisode(item),
    BaseItemKind.tvChannel => item.currentProgram?.name ?? '',
    BaseItemKind.movie || BaseItemKind.series => '${item.productionYear ?? ''}',
    BaseItemKind.recording || BaseItemKind.musicVideo => item.playedLine,
    _ => item.artistLine,
  };

  static String describeEpisode(BaseItemDto episode) => [?episode.episodeCode, ?episode.name].join(' · ');

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.value,
    'name': name,
    if (detail.isNotEmpty) 'detail': detail,
    'pictureOf': ?picture?.itemId,
    'picture': ?picture?.tag,
    'playedAt': ?playedAt?.toIso8601String(),
    'progress': ?progress,
  };
}
