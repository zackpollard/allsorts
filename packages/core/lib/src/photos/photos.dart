import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_query.dart';
import '../library/library.dart';
import '../library/paged_list.dart';
import '../ports.dart';
import '../preferences.dart';
import 'photo_reel.dart';

extension PhotoFacts on BaseItemDto {
  /// Holds pictures rather than being one.
  bool get isPhotoFolder => type == BaseItemKind.folder || type == BaseItemKind.photoAlbum;

  /// When the picture was taken, by the clock of the camera. The server says so, but as if that were UTC.
  DateTime? get takenAt {
    final date = premiereDate;
    return date == null || date.year <= 1 ? null : DateTime(date.year, date.month, date.day, date.hour, date.minute);
  }
}

/// What cameras write down, in the way photographers write it.
extension CameraFacts on BaseItemDto {
  String? get camera {
    final names = [
      for (final name in [cameraMake, cameraModel])
        if (name != null && name.trim().isNotEmpty) name.trim(),
    ];
    // Many models already begin with the name of their maker.
    final isRepeated = names.length == 2 && names.last.toLowerCase().startsWith(names.first.toLowerCase());
    return names.isEmpty ? null : (isRepeated ? names.last : names.join(' '));
  }

  /// `1/250 s   f/5.6   ISO 400   35 mm`.
  String? get exposure {
    final facts = [
      if (exposureTime case final double seconds when seconds > 0)
        seconds < 1 ? '1/${(1 / seconds).round()} s' : '${_short(seconds)} s',
      // The server hands out the number in the file, which counts in halvings of the light.
      if (aperture case final double halvings when halvings > 0) 'f/${_short(pow(2, halvings / 2).toDouble())}',
      if (isoSpeedRating case final int iso when iso > 0) 'ISO $iso',
      if (focalLength case final double length when length > 0) '${_short(length)} mm',
    ];
    return facts.isEmpty ? null : facts.join('   ');
  }

  /// `4000 × 3000`.
  String? get pictureSize => (width ?? 0) > 0 && (height ?? 0) > 0 ? '$width × $height' : null;

  /// `63.3833° N, 19.0500° W`.
  String? get place {
    if (latitude == null || longitude == null) {
      return null;
    }

    String write(double angle, String positive, String negative) =>
        '${angle.abs().toStringAsFixed(4)}° ${angle < 0 ? negative : positive}';
    return '${write(latitude!, 'N', 'S')}, ${write(longitude!, 'E', 'W')}';
  }

  static String _short(double value) => value.toStringAsFixed(1).replaceFirst('.0', '');
}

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
  PhotoPreferences(KeyValueStore store, String accountId, {PhotoOrder initialOrder = PhotoOrder.name})
    : slideSeconds = Setting.number(store, '$accountId/slide_seconds', initial: 5),
      order = Setting.choice(store, '$accountId/photo_order', PhotoOrder.values, initial: initialOrder);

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

  /// The pictures of a list and of the folders in it, from the first one or in any order.
  Future<PhotoReel> reelOf(ItemQuery list, {bool hasFolders = false, bool isShuffled = false}) async {
    // Cameras count from 1 again and again, so names say nothing across folders.
    final isByDate = hasFolders && list.sort == ItemSort.name;
    final ordered = isByDate ? list.copyWith(sort: PhotoOrder.oldest.sort, order: PhotoOrder.oldest.order) : list;
    final reel = PhotoReel(_library.list(_picturesIn(ordered, isRecursive: true)));
    if (isShuffled) {
      await reel.ensure();
      if (reel.items.failure case final Exception error) {
        throw error;
      }

      reel.shuffleAll();
    }
    return reel;
  }

  /// The videos of a list, as many as one press of Play puts in the queue.
  Future<List<BaseItemDto>> getVideos(ItemQuery list, {bool isShuffled = false}) async =>
      (await _client.library.getItems(
        parentId: list.parentId,
        recursive: true,
        includeItemTypes: [BaseItemKind.video],
        sortBy: isShuffled ? [ItemSortBy.random] : list.sort.fieldsFor(const [BaseItemKind.video]),
        sortOrder: [list.order ?? list.sort.order],
        filters: list.filters.isEmpty ? null : [...list.filters],
        limit: queueLimit,
      )).items;

  /// The pictures of a list, starting at one of them. [guess] is where it probably is.
  Future<PhotoReel> reelAt(BaseItemDto item, {required ItemQuery list, int guess = 0}) async {
    final query = _picturesIn(list, isRecursive: list.isRecursive);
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

  ItemQuery _picturesIn(ItemQuery list, {required bool isRecursive}) => ItemQuery(
    parentId: list.parentId,
    kinds: list.kinds.contains(BaseItemKind.photo) ? list.kinds : _pictures,
    isRecursive: isRecursive,
    sort: list.sort,
    order: list.order,
    filters: list.filters,
  );
}
