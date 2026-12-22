import 'package:jellyfin_api/jellyfin_api.dart';

/// Titles with a picture worth filling the screen with, in random order and without end.
class PictureShow {
  PictureShow({required JellyfinClient client, required bool isForAllAges})
    : _client = client,
      _isForAllAges = isForAllAges;

  static const _batch = 60;

  /// The server knows how this compares with the ratings of other countries.
  static const _oldestRating = 'PG-13';

  /// What the server takes for having no rating.
  static const _unrated = {'n/a', 'unrated', 'not rated', 'nr'};

  final JellyfinClient _client;
  final bool _isForAllAges;
  final _left = <BaseItemDto>[];

  /// Null when the library has nothing to show.
  Future<BaseItemDto?> next() async {
    if (_left.isEmpty) {
      _left.addAll(await _load());
    }
    return _left.isEmpty ? null : _left.removeLast();
  }

  Future<List<BaseItemDto>> _load() async {
    final found = await _client.library.getItems(
      recursive: true,
      includeItemTypes: [BaseItemKind.movie, BaseItemKind.series, BaseItemKind.musicArtist],
      imageTypes: [ImageType.backdrop],
      sortBy: [ItemSortBy.random],
      maxOfficialRating: _isForAllAges ? _oldestRating : null,
      enableImageTypes: [ImageType.backdrop, ImageType.logo],
      imageTypeLimit: 1,
      enableUserData: false,
      enableTotalRecordCount: false,
      limit: _batch,
    );
    return [...found.items.where((item) => !_isForAllAges || _isRated(item))];
  }

  /// The server lets through what has no rating at all. Artists never have one.
  bool _isRated(BaseItemDto item) =>
      item.type == BaseItemKind.musicArtist ||
      (item.officialRating != null && !_unrated.contains(item.officialRating!.trim().toLowerCase()));
}
