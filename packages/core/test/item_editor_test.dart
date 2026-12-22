import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

(ItemEditor, FakeServer, Library) newSut(Map<String, Object?> answers) {
  final server = FakeServer(answers);
  final client = server.client();
  final library = Library(client: client, logger: MemoryLogger());
  return (ItemEditor(client: client, library: library), server, library);
}

void main() {
  test('delete tells lists to reload', () async {
    final (sut, server, library) = newSut({'DELETE /Items/m1': 204});

    await sut.delete('m1');

    expect(server.requests, hasLength(1));
    expect(library.revision.value, 1);
  });

  test('forgetPosition keeps the item unwatched', () async {
    final (sut, server, library) = newSut({'POST /UserItems/m1/UserData': <String, Object?>{}});

    await sut.forgetPosition('m1');

    expect(server.requests.single.body, {'PlaybackPositionTicks': 0});
    expect(library.revision.value, 1);
  });

  test('deleteSubtitles tells lists to reload', () async {
    final (sut, server, library) = newSut({'DELETE /Videos/m1/Subtitles/2': 204});

    await sut.deleteSubtitles('m1', 2);

    expect(server.requests, hasLength(1));
    expect(library.revision.value, 1);
  });

  for (final (kind, mode, isText, isImages) in [
    (RefreshKind.newFiles, 'Default', 'false', 'false'),
    (RefreshKind.missing, 'FullRefresh', 'false', 'false'),
    (RefreshKind.replaceText, 'FullRefresh', 'true', 'false'),
    (RefreshKind.replaceAll, 'FullRefresh', 'true', 'true'),
  ]) {
    test('refresh asks for ${kind.name}', () async {
      final (sut, server, library) = newSut({'POST /Items/m1/Refresh': 204});

      await sut.refresh('m1', kind);

      final query = server.requests.single.uri.queryParameters;
      expect((query['metadataRefreshMode'], query['imageRefreshMode']), (mode, mode));
      expect((query['replaceAllMetadata'], query['replaceAllImages']), (isText, isImages));
      expect(library.revision.value, 0);
    });
  }
}
