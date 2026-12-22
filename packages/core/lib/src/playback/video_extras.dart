import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/artwork.dart';
import '../library/item_facts.dart';
import '../ports.dart';
import 'chapters.dart';
import 'offers.dart';

/// What the server has to go with a video. None of it is worth stopping a video for, so failures are only logged.
class VideoExtras {
  const VideoExtras({required JellyfinClient client, required Logger logger}) : _client = client, _logger = logger;

  final JellyfinClient _client;
  final Logger _logger;

  /// What the server's owner wants shown first, such as trailers.
  Future<List<BaseItemDto>> getIntros(String id) =>
      _orNothing('intros', () async => (await _client.library.getIntros(itemId: id)).items);

  /// The rest of a film that is spread over several files.
  Future<List<BaseItemDto>> getParts(String id) =>
      _orNothing('other parts', () async => (await _client.video.getAdditionalPart(itemId: id)).items);

  /// The episode before this one, if there is any.
  Future<List<BaseItemDto>> getEpisodeBefore(BaseItemDto episode) => _orNothing('episode before', () async {
    final neighbours = (await _client.show.getEpisodes(
      seriesId: episode.seriesId!,
      adjacentTo: episode.id,
      isMissing: false,
    )).items;
    final index = neighbours.indexWhere((other) => other.id == episode.id);
    return index < 1 ? const [] : [neighbours[index - 1]];
  });

  Future<List<Segment>> getSegments(String sourceId, {required List<MediaSegmentType> types}) =>
      _orNothing('segments', () async {
        final found = await _client.mediaSegment.getItemSegments(itemId: sourceId, includeSegmentTypes: types);
        return [
          for (final MediaSegmentDto(:type, :startTicks, :endTicks) in found.items)
            if (types.contains(type) && endTicks != null)
              Segment(type: type!, start: (startTicks ?? 0).ticks, end: endTicks.ticks),
        ];
      });

  /// The chapters of one version of an item. Other versions than the item's own keep theirs to themselves.
  Future<List<Chapter>> getChapters(BaseItemDto item, MediaSourceInfo source) => _orNothing('chapters', () async {
    final isOwn = source.id == item.id || item.mediaSources.length < 2;
    final owner = isOwn ? item : await _client.library.getItem(itemId: source.id!);
    return [
      for (final (index, chapter) in owner.chapters.indexed)
        Chapter(
          name: chapter.name ?? '${index + 1}',
          start: (chapter.startPositionTicks ?? 0).ticks,
          picture: chapter.imageTag == null
              ? null
              : Artwork(itemId: owner.id!, type: ImageType.chapter, tag: chapter.imageTag!, index: index),
        ),
    ];
  });

  /// What the server does to the video this device plays. Null when it sends the file as it is.
  Future<TranscodingInfo?> getConversion() async {
    final sessions = await _orNothing(
      'conversion',
      () => _client.session.getSessions(deviceId: _client.identity.deviceId),
    );
    return sessions.map((session) => session.transcodingInfo).nonNulls.firstOrNull;
  }

  Future<List<T>> _orNothing<T>(String what, Future<List<T>> Function() load) async {
    try {
      return await load();
    } on Exception catch (error, stack) {
      _logger.error('Could not load the $what', error, stack);
      return const [];
    }
  }
}
