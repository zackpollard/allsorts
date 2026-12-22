import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import 'item_source.dart';
import 'library.dart';
import 'paged_list.dart';

enum PlaylistRight { none, view, edit }

/// What someone may do with a playlist, and who else can see it.
class PlaylistAccess {
  const PlaylistAccess({this.canEdit = false, this.isOwner = false, this.isPublic = false, this.shares = const []});

  final bool canEdit;

  /// Only the owner may share it with people one by one.
  final bool isOwner;

  /// Everyone on the server can see it.
  final bool isPublic;
  final List<PlaylistUserPermissions> shares;

  PlaylistRight rightOf(String userId) {
    final share = shares.where((share) => share.userId == userId).firstOrNull;
    return share == null ? PlaylistRight.none : ((share.canEdit ?? false) ? PlaylistRight.edit : PlaylistRight.view);
  }
}

/// Playlists and what is in them. Whoever made one decides who else may see or change it.
class Playlists {
  Playlists({required JellyfinClient client, required Library library, required String userId})
    : _client = client,
      _library = library,
      _userId = userId;

  final JellyfinClient _client;
  final Library _library;
  final String _userId;

  /// The ones this person may add to. The server only says so one at a time.
  Future<List<BaseItemDto>> getEditable() async {
    final all = (await _client.library.getItems(
      includeItemTypes: [BaseItemKind.playlist],
      recursive: true,
      sortBy: [ItemSortBy.sortName],
    )).items;
    final rights = <bool>[];
    while (rights.length < all.length) {
      final next = all.skip(rights.length).take(playlistRequestLimit);
      rights.addAll(await Future.wait([for (final playlist in next) _canEdit(playlist.id!)]));
    }
    return [
      for (final (index, playlist) in all.indexed)
        if (rights[index]) playlist,
    ];
  }

  Future<PlaylistAccess> getAccess(String id) async {
    final canEdit = await _canEdit(id);
    if (!canEdit) {
      return const PlaylistAccess();
    }

    final playlist = await _client.playlist.getPlaylist(playlistId: id);
    return PlaylistAccess(
      canEdit: true,
      isOwner: await _isOwner(id),
      isPublic: playlist.openAccess ?? false,
      shares: playlist.shares,
    );
  }

  PagedList<BaseItemDto> entries(String id) => PagedList(
    pageSize: pageSize,
    load: (start, limit) async {
      final page = await _client.playlist.getPlaylistItems(
        playlistId: id,
        startIndex: start,
        limit: limit,
        enableImageTypes: cardImages,
        imageTypeLimit: 1,
      );
      return (items: page.items, total: page.totalRecordCount ?? page.items.length);
    },
  );

  /// Private until its owner says otherwise.
  Future<String> create(String name, {List<String> itemIds = const []}) async {
    final created = await _client.playlist.createPlaylist(
      body: CreatePlaylistDto.of(name: name, ids: itemIds, userId: _userId, isPublic: false),
    );
    _library.markChanged();
    return created.id!;
  }

  Future<void> add(String id, List<String> itemIds) =>
      _change(_client.playlist.addItemToPlaylist(playlistId: id, ids: itemIds, userId: _userId));

  Future<void> rename(String id, String name) => _update(id, UpdatePlaylistDto.of(name: name));

  Future<void> setPublic(String id, {required bool isPublic}) => _update(id, UpdatePlaylistDto.of(isPublic: isPublic));

  /// Everyone a playlist can be shared with.
  Future<List<UserDto>> getPeople() async => [
    ...(await _client.user.getUsers()).where((person) => person.id != _userId),
  ];

  /// Written as a whole, because the server fails when asked to add one person to a private playlist.
  Future<void> share(String id, {required String userId, required PlaylistRight right}) async {
    final playlist = await _client.playlist.getPlaylist(playlistId: id);
    return _update(
      id,
      UpdatePlaylistDto.of(
        users: [
          ...playlist.shares.where((share) => share.userId != userId),
          if (right != PlaylistRight.none)
            PlaylistUserPermissions.of(userId: userId, canEdit: right == PlaylistRight.edit),
        ],
      ),
    );
  }

  /// Takes out the entry at [index], which holds this item.
  Future<void> remove(String id, {required String itemId, required int index}) async {
    final ids = await _duplicated(id, itemId);
    if (ids == null) {
      return _change(_client.playlist.removeItemFromPlaylist(playlistId: id, entryIds: [itemId]));
    }

    return _update(id, UpdatePlaylistDto.of(ids: ids..removeAt(_position(ids, itemId, index))));
  }

  Future<void> move(String id, {required String itemId, required int from, required int to}) async {
    final ids = await _duplicated(id, itemId);
    if (ids == null) {
      return _change(_client.playlist.moveItem(playlistId: id, itemId: itemId, newIndex: to));
    }

    ids.removeAt(_position(ids, itemId, from));
    return _update(id, UpdatePlaylistDto.of(ids: ids..insert(to.clamp(0, ids.length), itemId)));
  }

  /// The server names entries after their item. When the same song is in a playlist twice, it would remove
  /// both, and move the wrong one. Then the whole list has to be written anew. Null when that is not needed.
  Future<List<String>?> _duplicated(String id, String itemId) async {
    final ids = (await _client.playlist.getPlaylist(playlistId: id)).itemIds;
    return ids.where((other) => other == itemId).length > 1 ? ids : null;
  }

  /// Entries this person may not see are in the full list too, so theirs can be further down.
  int _position(List<String> ids, String itemId, int index) {
    final position = ids.indexOf(itemId, index.clamp(0, ids.length));
    return position < 0 ? ids.lastIndexOf(itemId) : position;
  }

  Future<void> _update(String id, UpdatePlaylistDto change) =>
      _change(_client.playlist.updatePlaylist(playlistId: id, body: change));

  Future<void> _change(Future<void> request) async {
    await request;
    _library.markChanged();
  }

  /// Not found means that the playlist can be seen but not changed.
  Future<bool> _canEdit(String id) async {
    try {
      return (await _client.playlist.getPlaylistUser(playlistId: id, userId: _userId)).canEdit ?? false;
    } on RequestRejected {
      return false;
    }
  }

  Future<bool> _isOwner(String id) async {
    try {
      await _client.playlist.getPlaylistUsers(playlistId: id);
      return true;
    } on RequestRejected {
      return false;
    }
  }
}
