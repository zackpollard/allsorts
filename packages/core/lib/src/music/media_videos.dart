import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/home.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../live_tv/live_tv.dart';
import '../playback/play_queue.dart';
import 'media_entry.dart';
import 'music_facts.dart';

/// Which kinds of video a server has for someone, to name only places that hold something.
typedef MediaVideoPlaces = ({bool hasFilms, bool hasSeries, bool hasVideos, bool hasLiveTv});

/// Films, series and what is on TV for a [MediaTree]. Whoever drives only listens to them, so all that comes from here to
/// play is [MusicFacts.asSound].
class MediaVideos {
  MediaVideos({
    required JellyfinClient client,
    required Library library,
    required LiveTv liveTv,
    required Home Function() findHome,
  }) : _client = client,
       _library = library,
       _liveTv = liveTv,
       _findHome = findHome;

  /// Neither films nor part of a series.
  static const looseVideos = [BaseItemKind.musicVideo, BaseItemKind.video];

  final JellyfinClient _client;
  final Library _library;
  final LiveTv _liveTv;

  /// Knows what someone would go on with, by their own settings.
  final Home Function() _findHome;

  /// The type of a library does not say enough: some hold anything, and home videos may be nothing but photos.
  Future<MediaVideoPlaces> findPlaces() async {
    final [hasFilms, hasSeries, hasVideos, hasLiveTv] = await Future.wait([
      _hasAny(const [BaseItemKind.movie]),
      _hasAny(const [BaseItemKind.series]),
      _hasAny(looseVideos),
      _library.getViews().then((views) => views.any((view) => view.collectionType == CollectionType.livetv)),
    ]);
    return (hasFilms: hasFilms, hasSeries: hasSeries, hasVideos: hasVideos, hasLiveTv: hasLiveTv);
  }

  Future<bool> _hasAny(List<BaseItemKind> kinds) async => (await _client.library.getItems(
    recursive: true,
    includeItemTypes: kinds,
    enableImages: false,
    enableUserData: false,
    enableTotalRecordCount: false,
    limit: 1,
  )).items.isNotEmpty;

  Future<List<MediaTitle>> getBegun() async =>
      _name((await _findHome().getResume(MediaType.video)).take(mediaBegunLimit));

  Future<List<MediaTitle>> getNextUp() async => _name((await _findHome().getNextUp()).take(mediaBegunLimit));

  /// By number, with what is on right now.
  Future<List<BaseItemDto>> getChannels() => _askChannels();

  Future<List<BaseItemDto>> getFavoriteChannels() => _askChannels(isFavorite: true, limit: mediaRecentLimit);

  Future<List<BaseItemDto>> _askChannels({bool? isFavorite, int? limit}) async =>
      (await _client.liveTv.getLiveTvChannels(
        isFavorite: isFavorite,
        limit: limit,
        addCurrentProgram: true,
        enableImageTypes: const [ImageType.primary],
        imageTypeLimit: 1,
      )).items;

  /// Those that are being made come first, and by themselves.
  Future<({List<MediaTitle> running, List<MediaTitle> finished})> getRecordings() async {
    final [running, finished] = await Future.wait([
      _liveTv.getRunningRecordings(),
      _client.liveTv
          .getRecordings(
            isInProgress: false,
            enableImageTypes: const [ImageType.primary],
            imageTypeLimit: 1,
            enableTotalRecordCount: false,
            limit: mediaListLimit,
          )
          .then((answer) => answer.items),
    ]);
    final ids = {for (final recording in running) recording.id};
    return (running: _name(running), finished: _name(finished.where((recording) => !ids.contains(recording.id))));
  }

  static List<MediaTitle> _name(Iterable<BaseItemDto> items) => [for (final item in items) MediaTitle.of(item)];

  /// The one to go on with, and the episodes around it. Specials come last, which the server puts first.
  Future<({BaseItemDto? next, List<BaseItemDto> episodes})> openSeries(String id, {required int limit}) async {
    final [next, all] = await Future.wait([
      _library.getSeriesNextUp(id).then((next) => [?next]),
      _client.show
          .getEpisodes(
            seriesId: id,
            isMissing: false,
            enableImageTypes: const [ImageType.primary],
            imageTypeLimit: 1,
            limit: longListLimit,
          )
          .then((answer) => answer.items),
    ]);
    bool isSpecial(BaseItemDto episode) => episode.parentIndexNumber == specialsSeason;
    final episodes = [...all.where((episode) => !isSpecial(episode)), ...all.where(isSpecial)];
    final place = episodes.indexWhere((episode) => episode.id == next.firstOrNull?.id);
    return (next: next.firstOrNull, episodes: takeAround(episodes, place < 0 ? 0 : place, limit: limit).$1);
  }

  /// A film or a recording from where it was left, or a channel.
  Future<MediaPlay> playOne(String id) async => switch (await _library.getItems([id])) {
    [final item] => _play([item]),
    // The lists of the server have no channels in them.
    _ => _play([await _library.getItem(id)]),
  };

  /// An episode from where it was left, and those after it.
  Future<MediaPlay> playEpisode(String id) async {
    final episode = await _library.getItem(id);
    return _play([episode, ...await _library.getFollowing(episode)]);
  }

  Future<MediaPlay> playSeries(String id) async => switch (await _library.getSeriesNextUp(id)) {
    final BaseItemDto next => _play([next, ...await _library.getFollowing(next)]),
    null => const MediaPlay([]),
  };

  static MediaPlay _play(List<BaseItemDto> items) =>
      MediaPlay([for (final item in items) item.asSound], from: items.first.resumePosition);
}
