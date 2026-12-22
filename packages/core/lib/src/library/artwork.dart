import 'package:jellyfin_api/jellyfin_api.dart';

/// One picture on the server. The tag changes when the picture does.
class Artwork {
  const Artwork({required this.itemId, required this.type, required this.tag, this.index});

  final String itemId;
  final ImageType type;
  final String tag;

  /// Which one, where an item has several of a kind, such as chapters.
  final int? index;

  /// The tag alone does not say which picture it is: programmes of one guide share it.
  @override
  bool operator ==(Object other) =>
      other is Artwork && (other.itemId, other.type, other.tag, other.index) == (itemId, type, tag, index);

  @override
  int get hashCode => Object.hash(itemId, type, tag, index);

  /// Asks for the size shown, so a TV never decodes a full-size poster. The server can also blur it.
  Uri uri(JellyfinClient client, {required int width, int? blur}) => switch (index) {
    null => client.image.getItemImageUri(
      itemId: itemId,
      imageType: type,
      tag: tag,
      fillWidth: width,
      quality: 90,
      blur: blur,
    ),
    final index => client.image.getItemImageByIndexUri(
      itemId: itemId,
      imageType: type,
      imageIndex: index,
      tag: tag,
      fillWidth: width,
      quality: 90,
      blur: blur,
    ),
  };

  /// The whole picture, no larger than this either way. The server also turns photos upright.
  Uri uriWithin(JellyfinClient client, {required int width, required int height}) => client.image.getItemImageUri(
    itemId: itemId,
    imageType: type,
    tag: tag,
    maxWidth: width,
    maxHeight: height,
    quality: 90,
  );
}

/// Artwork from the item itself, or from its series where the item has none.
extension ItemArtwork on BaseItemDto {
  Artwork? get poster => switch (type) {
    BaseItemKind.episode => _artwork(seriesId, ImageType.primary, seriesPrimaryImageTag) ?? _own(ImageType.primary),
    BaseItemKind.season => _own(ImageType.primary) ?? _artwork(seriesId, ImageType.primary, seriesPrimaryImageTag),
    // The songs of an album share a picture, so that they share one download.
    BaseItemKind.audio => _artwork(albumId, ImageType.primary, albumPrimaryImageTag) ?? _own(ImageType.primary),
    _ => _own(ImageType.primary),
  };

  Artwork? get wide => switch (type) {
    BaseItemKind.episode ||
    BaseItemKind.photo ||
    BaseItemKind.photoAlbum ||
    BaseItemKind.video => _own(ImageType.primary) ?? _own(ImageType.thumb) ?? _inherited ?? backdrop,
    _ => _own(ImageType.thumb) ?? _inherited ?? backdrop ?? _own(ImageType.primary),
  };

  /// The same without giving anything away: for an episode, a picture of its series.
  Artwork? get seriesWide => type == BaseItemKind.episode ? _inherited ?? backdrop ?? wide : wide;

  Artwork? get backdrop =>
      _artwork(id, ImageType.backdrop, backdropImageTags.firstOrNull) ??
      _artwork(parentBackdropItemId, ImageType.backdrop, parentBackdropImageTags.firstOrNull);

  Artwork? get logo => _own(ImageType.logo) ?? _artwork(parentLogoItemId, ImageType.logo, parentLogoImageTag);

  /// The logo of a channel, or of the channel that something is on.
  Artwork? get channelLogo => type == BaseItemKind.tvChannel
      ? _own(ImageType.primary)
      : _artwork(channelId, ImageType.primary, channelPrimaryImageTag);

  Artwork? get _inherited => _artwork(parentThumbItemId, ImageType.thumb, parentThumbImageTag);

  Artwork? _own(ImageType type) => _artwork(id, type, imageTags?[type.value] as String?);

  static Artwork? _artwork(String? itemId, ImageType type, String? tag) =>
      itemId == null || tag == null ? null : Artwork(itemId: itemId, type: type, tag: tag);
}

extension RuleArtwork on SeriesTimerInfoDto {
  Artwork? get wide =>
      ItemArtwork._artwork(parentThumbItemId, ImageType.thumb, parentThumbImageTag) ??
      ItemArtwork._artwork(parentPrimaryImageItemId, ImageType.primary, parentPrimaryImageTag);
}
