import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/reading_facts.dart';
import '../constants.dart';
import '../ports.dart';
import 'collections.dart';
import 'item_abilities.dart';
import 'item_facts.dart';
import 'library.dart';

/// One item, as its page shows it.
class ItemDetails {
  const ItemDetails({required this.item, required this.version, this.nextUp, this.following});

  final BaseItemDto item;

  /// The version of the film or episode in question. The server keeps each as an item of its own,
  /// with its own resume point. The same as [item] when there is only one.
  final BaseItemDto version;

  /// For a series, the episode its play button starts.
  final BaseItemDto? nextUp;

  /// For an episode that was watched, the one after it.
  final BaseItemDto? following;

  MediaSourceInfo? get source =>
      version.mediaSources.where((source) => source.id == version.id).firstOrNull ?? version.mediaSources.firstOrNull;

  /// Tracks, in the order to choose from: what is in the file comes first, then forced and default ones.
  List<MediaStream> tracks(MediaStreamType type) {
    int rank(MediaStream stream) => [
      stream.isExternal ?? false,
      !(stream.isForced ?? false),
      !(stream.isDefault ?? false),
    ].fold(0, (rank, isLater) => rank * 2 + (isLater ? 1 : 0));
    return [...?source?.mediaStreams.where((stream) => stream.type == type)]..sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      return byRank == 0 ? (a.index ?? 0).compareTo(b.index ?? 0) : byRank;
    });
  }
}

/// What belongs to an item, shown below it.
class RelatedItems {
  const RelatedItems({
    this.seasons = const [],
    this.parts = const [],
    this.volumes = const [],
    this.extras = const [],
    this.programs = const [],
    this.collections = const [],
    this.similar = const [],
    this.isComplete = true,
  });

  final List<BaseItemDto> seasons;

  /// The rest of a film that comes in several files.
  final List<BaseItemDto> parts;

  /// The comics of the same series, or the files of the same audiobook, this one included.
  final List<BaseItemDto> volumes;
  final List<BaseItemDto> extras;

  /// When a series is on TV.
  final List<BaseItemDto> programs;
  final List<BaseItemDto> collections;
  final List<BaseItemDto> similar;

  /// Whether the server could be reached for all of it.
  final bool isComplete;
}

/// Loads what the page about one item shows.
class DetailsLoader {
  DetailsLoader({
    required JellyfinClient client,
    required Library library,
    required Collections collections,
    required Logger logger,
    MediaSourceInfo? Function(BaseItemDto item)? findVersion,
  }) : _client = client,
       _library = library,
       _collections = collections,
       _logger = logger,
       _findVersion = findVersion;

  /// The server finds nothing like the others, or takes long to say so.
  static const _comparable = {
    BaseItemKind.movie,
    BaseItemKind.series,
    BaseItemKind.trailer,
    BaseItemKind.playlist,
    BaseItemKind.musicAlbum,
    BaseItemKind.musicArtist,
    BaseItemKind.audio,
  };

  final JellyfinClient _client;
  final Library _library;
  final Collections _collections;
  final Logger _logger;

  /// Finds the version this device plays best.
  final MediaSourceInfo? Function(BaseItemDto item)? _findVersion;

  /// Starts with the version watched last, unless another is asked for.
  Future<ItemDetails> load(String id, {String? versionId}) async {
    final item = await _library.getItem(id);
    // The server puts the version watched last first.
    final first = item.mediaSources.length > 1 ? _findVersion?.call(item) ?? item.mediaSources.first : null;
    final wanted = versionId ?? first?.id ?? id;
    final isWatchedEpisode = item.type == BaseItemKind.episode && item.isPlayed && !item.isStarted;
    final (version, nextUp, following) = await (
      wanted == item.id ? Future.value(item) : _optional(_library.getItem(wanted), item),
      item.type == BaseItemKind.series ? _optional(_library.getSeriesNextUp(id), null) : Future.value(null),
      isWatchedEpisode ? _optional(_library.getFollowing(item, limit: 1), const []) : Future.value(const []),
    ).wait;
    return ItemDetails(item: item, version: version, nextUp: nextUp, following: following.firstOrNull);
  }

  /// The page is useful without these, so whatever fails stays as it is [known].
  Future<RelatedItems> loadRelated(
    BaseItemDto item, {
    bool hasLiveTv = false,
    RelatedItems known = const RelatedItems(),
  }) async {
    final id = item.id!;
    final isSeries = item.type == BaseItemKind.series;
    final seriesId = isSeries ? id : item.seriesId;
    var isComplete = true;
    Future<List<BaseItemDto>> load(
      List<BaseItemDto> known,
      Future<List<BaseItemDto>> Function() request, {
      required bool when,
    }) => when
        ? _optional(request(), known, onFailure: (error) => isComplete &= error is! ServerUnreachable)
        : Future.value(const []);

    final [seasons, parts, volumes, extras, programs, collections, similar] = await Future.wait([
      load(known.seasons, () => _library.getSeasons(seriesId!), when: seriesId != null),
      load(
        known.parts,
        () async => (await _client.video.getAdditionalPart(itemId: id)).items,
        when: (item.partCount ?? 1) > 1,
      ),
      load(known.volumes, () => _library.getVolumes(item), when: item.wholeName != null),
      load(
        known.extras,
        () => _client.library.getSpecialFeatures(itemId: id),
        when: (item.specialFeatureCount ?? 0) > 0,
      ),
      load(known.programs, () => _getPrograms(id), when: isSeries && hasLiveTv),
      load(known.collections, () => _collections.getContaining(item), when: item.canJoinCollection),
      load(known.similar, () => _library.getSimilar(id), when: _comparable.contains(item.type)),
    ]);
    return RelatedItems(
      seasons: seasons,
      parts: parts,
      volumes: volumes.length > 1 ? volumes : const [],
      extras: extras,
      programs: programs,
      collections: collections,
      similar: similar,
      isComplete: isComplete,
    );
  }

  /// The ones on the server. Links to trailers elsewhere are on the item.
  Future<List<BaseItemDto>> getTrailers(String id) => _client.library.getLocalTrailers(itemId: id);

  Future<List<BaseItemDto>> _getPrograms(String seriesId) async => (await _client.liveTv.getLiveTvPrograms(
    librarySeriesId: seriesId,
    hasAired: false,
    sortBy: [ItemSortBy.startDate],
    limit: shelfLimit,
  )).items;

  Future<T> _optional<T>(Future<T> request, T fallback, {void Function(Exception error)? onFailure}) =>
      request.onError<Exception>((error, stack) {
        _logger.error('Part of the page failed', error, stack);
        onFailure?.call(error);
        return fallback;
      });
}
