@Tags(['live'])
library;

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'live.dart';

/// What a server makes of doing the same with several titles, and of undoing that. All is as it was afterwards.
void main() => withServer('batch', (find) {
  late BatchEditor sut;
  late Playlists playlists;
  late Collections collections;
  late ItemEditor editor;
  setUp(() {
    final LiveContext(:client, :library, :user) = find();
    editor = ItemEditor(client: client, library: library);
    playlists = Playlists(client: client, library: library, userId: user.id!);
    collections = Collections(client: client, library: library);
    sut = BatchEditor(client: client, library: library, editor: editor, playlists: playlists, collections: collections);
  });

  Future<List<BaseItemDto>> list(BaseItemKind kind, {String? parentId}) async => (await find().client.library.getItems(
    recursive: true,
    parentId: parentId,
    includeItemTypes: [kind],
    sortBy: const [ItemSortBy.sortName],
    isMissing: false,
    limit: 3,
  )).items;

  /// How far someone has come with each.
  List<Object?> read(List<BaseItemDto> titles) => [
    for (final BaseItemDto(:id, :userData) in titles)
      (id, userData?.played, userData?.playbackPositionTicks, userData?.playCount, userData?.lastPlayedDate),
  ];

  test('a series that was begun is as it was after undo', () async {
    final client = find().client;
    final series = (await list(BaseItemKind.series)).first;
    final episodes = await list(BaseItemKind.episode, parentId: series.id);
    await client.userData.markUnplayedItem(itemId: series.id!);
    addTearDown(() => client.userData.markUnplayedItem(itemId: series.id!));
    await client.userData.markPlayedItem(itemId: episodes[0].id!, datePlayed: DateTime.utc(2026, 1, 2));
    await editor.forgetPosition(episodes[1].id!);
    await client.userData.updateItemUserData(
      itemId: episodes[1].id!,
      body: UpdateUserItemDataDto.of(playbackPositionTicks: 600000000, lastPlayedDate: DateTime.utc(2026, 1, 3)),
    );
    final before = read(await list(BaseItemKind.episode, parentId: series.id));

    final result = await sut.setPlayed([await find().library.getItem(series.id!)], isPlayed: true, work: BatchWork());
    final marked = await list(BaseItemKind.episode, parentId: series.id);
    await result.undo!();

    expect(marked.map((episode) => episode.isPlayed), everyElement(isTrue));
    expect(read(await list(BaseItemKind.episode, parentId: series.id)), before);
  });

  test('a playlist and a collection are as they were after undo', () async {
    final films = await list(BaseItemKind.movie);
    final playlist = await playlists.create('batch-live', itemIds: [films.first.id!]);
    addTearDown(() => editor.delete(playlist));
    final collection = await collections.create('batch-live', itemIds: [films.first.id!]);
    addTearDown(() => editor.delete(collection));
    // Jellyfin 10.11 looks through a new collection, and now and then drops what comes and goes meanwhile.
    await Future<void>.delayed(const Duration(seconds: 2));

    final toPlaylist = await sut.addToPlaylist(playlist, films.sublist(1));
    expect((await playlists.entries(playlist).take(9)).length, 3);
    await toPlaylist.undo!();
    final toCollection = await sut.addToCollection(collection, films);
    expect(await collections.listIds(collection), hasLength(3));
    await toCollection.undo!();

    expect((await playlists.entries(playlist).take(9)).map((film) => film.id), [films.first.id]);
    expect(await collections.listIds(collection), {films.first.id});
  });

  test('two films become versions of one, and two again', () async {
    final films = (await list(BaseItemKind.movie)).sublist(0, 2);
    await sut.joinVersions(films);
    final joined = await find().library.getItem(films.first.id!);
    await editor.splitVersions(films.first.id!);

    expect(joined.mediaSources, hasLength(greaterThan(1)));
    expect((await find().library.getItem(films.first.id!)).mediaSources, hasLength(1));
  });

  test('says who may delete what', () async {
    expect((await sut.findRights(await list(BaseItemKind.movie))).map((film) => film.canDelete), everyElement(isTrue));
  });
});
