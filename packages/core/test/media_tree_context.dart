import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_music.dart';
import 'fakes.dart';

/// A [MediaTree] over a pretended server that has these items.
class TreeContext {
  TreeContext([Iterable<Map<String, Object?>> items = const [], this.onDevice]) : server = FakeMusic(items);

  final FakeMusic server;
  final MediaOnDevice? onDevice;
  final store = MemoryStore();
  final logger = MemoryLogger();
  var now = DateTime.utc(2026, 2);
  late final client = server.client();
  late final library = Library(client: client, logger: logger);
  late final memory = MediaMemory(
    store: store,
    accountId: 'a',
    isKnown: () => true,
    isUnnoted: () => false,
    now: () => now,
  );
  late final tree = newTree();
  late final changes = <String>[];

  /// As after a restart.
  MediaTree newTree() => MediaTree(
    client: client,
    library: library,
    music: Music(client: client, library: library, logger: logger, store: store, accountId: 'a'),
    videos: newVideos(client: client, library: library),
    memory: memory,
    say: (word) => word.name,
    logger: logger,
    now: () => now,
    onDevice: onDevice,
  );

  void left(
    List<String> ids, {
    int index = 0,
    String? partId,
    String type = 'Audio',
    Duration position = Duration.zero,
  }) => memory.last.value = LastQueue(
    title: MediaTitle.of(BaseItemDto({'Id': partId ?? ids[index], 'Name': 'Left ${ids[index]}', 'Type': type})),
    left: Halfway(itemIds: ids, index: index, partId: partId, position: position),
  );

  Future<List<(String, String)>> list(String id) async => [
    for (final entry in await tree.open(id)) (entry.id, entry.title),
  ];

  Future<List<String?>> play(String id) async => describePlay(await tree.play(id));
}

/// The IDs of what plays, from where it starts.
List<String?> describePlay(MediaPlay play) => [for (final item in play.items.skip(play.start)) item.id];

Matcher failsWith(MediaProblem problem) =>
    throwsA(isA<MediaException>().having((error) => error.problem, 'problem', problem));
