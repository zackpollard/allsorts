import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../portions.dart';
import 'item_source.dart';
import 'library.dart';
import 'paged_list.dart';

/// Things of one sort in a collection. Null for whatever has no group of its own.
class CollectionGroup {
  const CollectionGroup({required this.kind, required this.items});

  final BaseItemKind? kind;
  final List<BaseItemDto> items;
}

/// What is in a collection, in its own order.
class CollectionContents {
  const CollectionContents({this.groups = const [], this.list});

  final List<CollectionGroup> groups;

  /// Everything, when it is all of one kind or too much to group.
  final PagedList<BaseItemDto>? list;

  /// Not when a long list did not come. Its grid says why.
  bool get isEmpty => list == null ? groups.isEmpty : list!.total == 0;
}

/// Collections and what is in them. Changing them takes a right of its own.
class Collections {
  Collections({required JellyfinClient client, required Library library}) : _client = client, _library = library;

  /// In the order they are shown.
  static const _kinds = [
    BaseItemKind.movie,
    BaseItemKind.series,
    BaseItemKind.season,
    BaseItemKind.episode,
    BaseItemKind.video,
    BaseItemKind.musicVideo,
    BaseItemKind.musicAlbum,
    BaseItemKind.book,
    BaseItemKind.audioBook,
    BaseItemKind.boxSet,
  ];

  final JellyfinClient _client;
  final Library _library;

  Future<List<BaseItemDto>> getAll() async => (await _client.library.getItems(
    includeItemTypes: [BaseItemKind.boxSet],
    recursive: true,
    sortBy: [ItemSortBy.sortName],
  )).items;

  /// The collections something is in. Each version of a film is asked about, because only one of them is listed.
  Future<List<BaseItemDto>> getContaining(BaseItemDto item) async {
    final ids = {item.id!, for (final source in item.mediaSources) ?source.id};
    final found = await Future.wait([
      for (final id in ids.take(versionLimit))
        _client.library
            .getItemCollections(itemId: id)
            .then((page) => page.items)
            // The file of another version need not be an item of its own.
            .onError<RequestRejected>((_, _) => const []),
    ]);
    final seen = <String>{};
    return [
      for (final collection in found.expand((items) => items))
        if (seen.add(collection.id!)) collection,
    ];
  }

  Future<CollectionContents> getContents(String id) async {
    final page = await _getPage(id, start: 0, limit: collectionLimit);
    if (page.total > page.items.length) {
      return _listAll(
        PagedList(
          pageSize: pageSize,
          load: (start, limit) => _getPage(id, start: start, limit: limit),
        ),
      );
    }

    final byKind = <BaseItemKind?, List<BaseItemDto>>{};
    for (final item in page.items) {
      byKind.putIfAbsent(_kinds.contains(item.type) ? item.type : null, () => []).add(item);
    }
    if (byKind.length == 1) {
      return _listAll(PagedList.of(page.items));
    }

    return CollectionContents(
      groups: [
        for (final kind in [..._kinds, null])
          if (byKind[kind] case final List<BaseItemDto> items) CollectionGroup(kind: kind, items: items),
      ],
    );
  }

  Future<CollectionContents> _listAll(PagedList<BaseItemDto> list) async {
    await list.ensure(0);
    return CollectionContents(list: list);
  }

  /// Without an order in the request, the server answers in the collection's own.
  Future<({List<BaseItemDto> items, int total})> _getPage(String id, {required int start, required int limit}) async {
    final page = await _client.library.getItems(
      parentId: id,
      fields: cardFields,
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
      startIndex: start,
      limit: limit,
    );
    return (items: page.items, total: page.totalRecordCount ?? page.items.length);
  }

  /// Of all that is in one.
  Future<Set<String>> listIds(String id) async {
    final all = await _client.library.getItems(
      parentId: id,
      enableImages: false,
      enableUserData: false,
      enableTotalRecordCount: false,
    );
    return {for (final item in all.items) item.id!};
  }

  /// Locked, so that the server does not look for something of the same name on the internet.
  Future<String> create(String name, {List<String> itemIds = const []}) async {
    final created = await _client.collection.createCollection(
      name: name,
      ids: [...itemIds.take(idsPerRequest)],
      isLocked: true,
    );
    // Without any that are left, this only says that something is there now.
    await add(created.id!, [...itemIds.skip(idsPerRequest)]);
    return created.id!;
  }

  Future<void> add(String id, List<String> itemIds) =>
      _change(itemIds, (ids) => _client.collection.addToCollection(collectionId: id, ids: ids));

  Future<void> remove(String id, List<String> itemIds) =>
      _change(itemIds, (ids) => _client.collection.removeFromCollection(collectionId: id, ids: ids));

  Future<void> _change(List<String> itemIds, Future<void> Function(List<String> ids) change) async {
    for (final ids in portionsOf(itemIds, idsPerRequest)) {
      await change(ids);
    }
    _library.markChanged();
  }
}
