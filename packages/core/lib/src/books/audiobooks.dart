import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../library/plain_names.dart';
import '../music/music_facts.dart';
import 'reading_facts.dart';

/// A book to listen to, which may come in many files.
class Audiobook {
  const Audiobook(this.files);

  /// In their order. There is always one.
  final List<BaseItemDto> files;

  BaseItemDto get first => files.first;

  /// The server names the files, and knows the book as their album.
  String get name => (files.length > 1 ? first.wholeName : null) ?? first.name ?? '';

  String get author => first.artistLine;

  bool get isBegun => progress > 0 && progress < 1;

  /// How much of it was heard, from 0 to 1.
  double get progress {
    final total = files.fold(Duration.zero, (sum, file) => sum + (file.runtime ?? Duration.zero));
    final heard = files.fold(Duration.zero, (sum, file) => sum + _heardOf(file));
    return total == Duration.zero ? 0 : (heard.inMilliseconds / total.inMilliseconds).clamp(0, 1);
  }

  DateTime? get playedAt => _last?.userData?.lastPlayedDate;

  /// Which of [files] to go on with. The first when it is over, or was never begun.
  int get current {
    final last = _last;
    if (last == null) {
      return 0;
    }

    final index = files.indexOf(last);
    return last.isPlayed && !last.isStarted ? (index + 1) % files.length : index;
  }

  /// The file heard last. Someone may have moved on in the middle of the one before.
  BaseItemDto? get _last {
    final heard = [...files.where((file) => file.isStarted || file.isPlayed)];
    return heard.isEmpty ? null : heard.reduce((a, b) => _isLater(a, b) ? a : b);
  }

  static bool _isLater(BaseItemDto a, BaseItemDto b) {
    final longAgo = DateTime.utc(0);
    return (a.userData?.lastPlayedDate ?? longAgo).isAfter(b.userData?.lastPlayedDate ?? longAgo);
  }

  /// One that is heard for a second time is marked as played all the while.
  static Duration _heardOf(BaseItemDto file) => switch (file.userData?.playbackPositionTicks ?? 0) {
    > 0 && final int position => position.ticks,
    _ => file.isPlayed ? file.runtime ?? Duration.zero : Duration.zero,
  };
}

/// Finds the books that can be listened to.
class Audiobooks {
  Audiobooks({required JellyfinClient client}) : _client = client;

  final JellyfinClient _client;

  /// All of them, by name.
  Future<List<Audiobook>> getAll() async {
    final files = (await _client.library.getItems(
      recursive: true,
      includeItemTypes: const [BaseItemKind.audioBook],
      sortBy: const [ItemSortBy.album, ItemSortBy.parentIndexNumber, ItemSortBy.indexNumber, ItemSortBy.sortName],
      fields: const [ItemFields.parentId],
      enableImageTypes: const [ImageType.primary],
      imageTypeLimit: 1,
      enableTotalRecordCount: false,
      limit: longListLimit,
    )).items;
    final books = <Object, List<BaseItemDto>>{};
    for (final file in files) {
      final whole = file.wholeName;
      (books[whole == null ? file.id! : (file.parentId, whole)] ??= []).add(file);
    }
    return [for (final files in books.values) Audiobook(files)]
      ..sort((a, b) => plainName(a.name).compareTo(plainName(b.name)));
  }
}
