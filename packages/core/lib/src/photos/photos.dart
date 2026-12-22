import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_query.dart';
import '../library/library.dart';
import '../library/paged_list.dart';
import '../ports.dart';
import '../preferences.dart';
import 'photo_reel.dart';

/// The orders photos can be shown in.
enum PhotoOrder {
  name(ItemSort.name, SortOrder.ascending),
  oldest(ItemSort.released, SortOrder.ascending),
  newest(ItemSort.released, SortOrder.descending),
  added(ItemSort.added, SortOrder.descending);

  const PhotoOrder(this.sort, this.order);

  final ItemSort sort;
  final SortOrder order;
}

/// How one person likes to look at photos on this device.
class PhotoPreferences {
  PhotoPreferences(KeyValueStore store, String accountId)
    : slideSeconds = Setting.number(store, '$accountId/slide_seconds', initial: 5),
      order = Setting.choice(store, '$accountId/photo_order', PhotoOrder.values, initial: PhotoOrder.name);

  static const slideChoices = [3, 5, 8, 10, 15, 20, 30, 60];

  /// How long a slideshow shows each picture.
  final Setting<int> slideSeconds;
  final Setting<PhotoOrder> order;
}

/// Finds the pictures that belong together, for looking at them one after another.
class Photos {
  Photos({required JellyfinClient client, required Library library, required this.preferences})
    : _client = client,
      _library = library;

  /// What is looked at one after another. Home videos lie between the pictures of the same day.
  static const _pictures = [BaseItemKind.photo, BaseItemKind.video];

  final JellyfinClient _client;
  final Library _library;
  final PhotoPreferences preferences;

  /// What a list of photos shows, in the order this person likes.
  ItemQuery query({
    required String? parentId,
    List<BaseItemKind> kinds = const [],
    bool isRecursive = false,
    bool isFavoritesOnly = false,
  }) => ItemQuery(
    parentId: parentId,
    kinds: kinds,
    isRecursive: isRecursive,
    sort: preferences.order.value.sort,
    order: preferences.order.value.order,
    filters: {if (isFavoritesOnly) ItemFilter.isFavorite},
  );

  /// The pictures of a list without the folders between them.
  PhotoReel reelOf(ItemQuery list, {bool isRecursive = false}) =>
      PhotoReel(_library.list(_picturesIn(list, isRecursive)));

  /// The pictures of a list, starting at one of them. [guess] is where it probably is.
  Future<PhotoReel> reelAt(BaseItemDto item, {required ItemQuery list, int guess = 0}) async {
    final query = _picturesIn(list, list.isRecursive);
    final items = _library.list(query);
    await items.ensure(guess);
    if (items[guess]?.id == item.id) {
      return PhotoReel(items, start: guess);
    }

    final index = await _find(item.id!, query, guess: guess);
    return index == null ? _alone(item) : PhotoReel(items, start: index);
  }

  /// A picture found on its own, such as in a search, among the others in its folder.
  Future<PhotoReel> reelAround(BaseItemDto item) async {
    // Lists leave out which folder something is in.
    final folderId = item.parentId ?? (await _library.getItem(item.id!)).parentId;
    return folderId == null ? _alone(item) : reelAt(item, list: query(parentId: folderId));
  }

  /// Where in a long list something is. The server cannot be asked, so this goes through the names.
  Future<int?> _find(String id, ItemQuery query, {required int guess}) async {
    int? total;
    Future<int?> look(int start) async {
      final page = await _client.library.getItems(
        parentId: query.parentId,
        recursive: query.isRecursive,
        includeItemTypes: query.kinds,
        sortBy: query.sort.fieldsFor(query.kinds),
        sortOrder: [query.order ?? query.sort.order],
        filters: query.filters.isEmpty ? null : [...query.filters],
        enableImages: false,
        enableUserData: false,
        startIndex: start,
        limit: idPageSize,
      );
      total = page.totalRecordCount;
      final index = page.items.indexWhere((item) => item.id == id);
      return index < 0 ? null : start + index;
    }

    // Folders come first in most lists, so it is a little before the place it was seen at.
    var index = await look(max(0, guess - idPageSize ~/ 2));
    for (var start = 0; index == null && start < (total ?? 0); start += idPageSize) {
      index = await look(start);
    }
    return index;
  }

  PhotoReel _alone(BaseItemDto item) =>
      PhotoReel(PagedList(pageSize: pageSize, load: (_, _) async => (items: [item], total: 1)));

  ItemQuery _picturesIn(ItemQuery list, bool isRecursive) => ItemQuery(
    parentId: list.parentId,
    kinds: list.kinds.isEmpty ? _pictures : list.kinds,
    isRecursive: isRecursive || list.isRecursive,
    sort: list.sort,
    order: list.order,
    filters: list.filters,
  );
}
