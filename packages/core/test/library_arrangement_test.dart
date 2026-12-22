import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

void main() {
  const films = BaseItemDto({'Id': 'films'});
  const series = BaseItemDto({'Id': 'series'});

  Future<({LibraryArrangement sut, Profile profile, FakeServer server})> newContext([
    Map<String, Object?> configuration = const {},
  ]) async {
    final server = FakeServer({
      'GET /Users/Me': {'Id': 'u1', 'Configuration': configuration},
      'GET /DisplayPreferences/usersettings': {'CustomPrefs': <String, Object?>{}},
      'POST /Users/Configuration': 204,
    });
    final client = server.client();
    final profile = Profile(client: client, logger: MemoryLogger());
    await profile.load();
    return (sut: LibraryArrangement(client: client, profile: profile), profile: profile, server: server);
  }

  Object? saved(FakeServer server, String field) =>
      (server.requests.lastWhere((request) => request.method == 'POST').body! as Map<String, Object?>)[field];

  test('knows what is hidden, however the server writes its IDs', () async {
    final ctx = await newContext({
      'MyMediaExcludes': ['fi-lms'],
      'LatestItemsExcludes': ['series'],
    });

    expect((ctx.sut.isHidden(films).value, ctx.sut.isHidden(series).value), (true, false));
    expect((ctx.sut.isLeftOut(films).value, ctx.sut.isLeftOut(series).value), (false, true));
  });

  test('hides one library more, and shows it again', () async {
    final ctx = await newContext({
      'MyMediaExcludes': ['other'],
    });

    ctx.sut.isHidden(films).value = true;
    await pumpEventQueue();
    expect(saved(ctx.server, 'MyMediaExcludes'), ['other', 'films']);
    ctx.sut.isHidden(films).value = false;
    await pumpEventQueue();

    expect(saved(ctx.server, 'MyMediaExcludes'), ['other']);
  });

  test('shows a library again when the server refuses to hide it', () async {
    final ctx = await newContext();
    ctx.server.answers['POST /Users/Configuration'] = 403;

    ctx.sut.isHidden(films).value = true;
    await pumpEventQueue();

    expect(ctx.sut.isHidden(films).value, isFalse);
  });

  test('saves an order', () async {
    final ctx = await newContext();

    ctx.sut.saveOrder(const [series, films]);
    await pumpEventQueue();

    expect(saved(ctx.server, 'OrderedViews'), ['series', 'films']);
  });

  test('says when one of the libraries changed', () async {
    final ctx = await newContext();
    var changes = 0;
    final stop = ctx.sut.listen(const [films], () => changes++);

    ctx.sut.isLeftOut(films).value = true;
    ctx.sut.isLeftOut(series).value = true;
    expect(changes, 1);
    stop();
    ctx.sut.isLeftOut(films).value = false;

    expect(changes, 1);
  });
}
