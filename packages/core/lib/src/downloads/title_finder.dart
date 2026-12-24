import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_abilities.dart';
import '../library/item_facts.dart';
import '../library/item_source.dart';
import '../library/library.dart';
import 'download_wish.dart';

/// Asks the server for all there is to know about what someone wants to take along.
class TitleFinder {
  TitleFinder({required JellyfinClient client, required Library library})
    : _client = client,
      _library = library,
      _facts = ItemSource(client, fields: _fields),
      _marks = ItemSource(client, fields: const [ItemFields.canDownload]);

  /// Everything that the page of a title shows, or that playing it takes.
  static const _fields = [
    ItemFields.canDownload,
    ItemFields.chapters,
    ItemFields.customRating,
    ItemFields.dateCreated,
    ItemFields.externalUrls,
    ItemFields.genres,
    ItemFields.height,
    ItemFields.mediaSourceCount,
    ItemFields.mediaSources,
    ItemFields.mediaStreams,
    ItemFields.originalTitle,
    ItemFields.overview,
    ItemFields.parentId,
    ItemFields.path,
    ItemFields.people,
    ItemFields.primaryImageAspectRatio,
    ItemFields.productionLocations,
    ItemFields.providerIds,
    ItemFields.sortName,
    ItemFields.studios,
    ItemFields.taglines,
    ItemFields.tags,
    ItemFields.trickplay,
    ItemFields.width,
  ];

  final JellyfinClient _client;
  final Library _library;
  final ItemSource _facts;
  final ItemSource _marks;

  Future<List<BaseItemDto>> getFacts(Iterable<String> ids) => _facts.getInOrder([...ids]);

  /// Only what this person has marked, and whether they may still have it.
  Future<List<BaseItemDto>> getMarks(Iterable<String> ids) => _marks.getInOrder([...ids]);

  /// What the server keeps about one version of a title, as if it were one.
  Future<BaseItemDto> getVersion(String sourceId) => _library.getItem(sourceId);

  Future<List<BaseItemDto>> getTitles(BaseItemDto item, DownloadKind kind, {Set<String> refused = const {}}) async =>
      switch (kind) {
        DownloadKind.title => await getFacts([
          item.id!,
          // The rest of a film that is spread over several files.
          if ((item.partCount ?? 1) > 1)
            for (final part in (await _client.video.getAdditionalPart(itemId: item.id!)).items) part.id!,
        ]),
        DownloadKind.next => await _getNext(item.id!, refused: refused),
        DownloadKind.whole => [...(await _getAll(item)).where((title) => title.canTakeAlong && !title.isHolder)],
      };

  Future<List<BaseItemDto>> _getAll(BaseItemDto item) async => switch (item.type) {
    BaseItemKind.season => (await _client.show.getEpisodes(
      seriesId: item.seriesId!,
      seasonId: item.id,
      isMissing: false,
      fields: _fields,
      enableImageTypes: cardImages,
    )).items,
    BaseItemKind.playlist => await _getEntries(item.id!),
    BaseItemKind.audioBook => await getFacts([for (final file in await _library.getVolumes(item)) file.id!]),
    _ => (await _client.library.getItems(
      parentId: item.id,
      recursive: true,
      includeItemTypes: const [BaseItemKind.audio],
      sortBy: const [ItemSortBy.parentIndexNumber, ItemSortBy.indexNumber, ItemSortBy.sortName],
      fields: _fields,
      enableImageTypes: cardImages,
    )).items,
  };

  /// Some have thousands, and each comes with a lot.
  Future<List<BaseItemDto>> _getEntries(String id) async {
    final entries = <BaseItemDto>[];
    while (true) {
      final page = await _client.playlist.getPlaylistItems(
        playlistId: id,
        startIndex: entries.length,
        limit: idsPerRequest,
        fields: _fields,
        enableImageTypes: cardImages,
      );
      entries.addAll(page.items);
      if (page.items.length < idsPerRequest) {
        return entries;
      }
    }
  }

  /// From the one that this person is at, without those they have seen or do not want.
  Future<List<BaseItemDto>> _getNext(String seriesId, {required Set<String> refused}) async {
    final next = await _library.getSeriesNextUp(seriesId);
    if (next == null) {
      return const [];
    }

    final wanted = [
      next,
      ...await _library.getFollowing(next),
    ].where((episode) => !episode.isPlayed && !refused.contains(episode.id));
    return getFacts([for (final episode in wanted.take(nextEpisodeCount)) episode.id!]);
  }

  /// What [titles] belong to, without [holder], which is known.
  Future<List<BaseItemDto>> getParents(List<BaseItemDto> titles, {BaseItemDto? holder}) {
    final ids = {
      for (final title in [...titles, ?holder]) ...[
        title.seriesId,
        title.seasonId,
        title.albumId,
        title.albumArtists.firstOrNull?.id,
      ],
    };
    return getFacts(ids.nonNulls.toSet().difference({holder?.id}));
  }
}
