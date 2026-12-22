import 'dart:typed_data';

import 'package:client/components/stored_picture.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// Has something in place of each picture, until that is dropped.
class _DamagedPictures extends FakePictures {
  final _damaged = <Uri>{};

  @override
  Future<Uint8List> load(Uri uri, {required String serverId}) async =>
      _damaged.add(uri) ? Uint8List.fromList(const [1, 2, 3]) : super.load(uri, serverId: serverId);

  @override
  Future<bool> drop(Uri uri, {required String serverId}) async {
    await super.drop(uri, serverId: serverId);
    return true;
  }
}

void main() {
  testWidgets('the pictures of a server go with the last person on it', (tester) async {
    final ctx = TestContext(tester, const {});
    final accounts = ctx.services.accounts;
    Future<void> signIn(String serverId, String userId) => accounts.signIn(
      Account(
        serverId: serverId,
        serverName: serverId,
        baseUrl: Uri.parse('http://$serverId'),
        userId: userId,
        userName: userId,
        token: '$serverId$userId',
      ),
    );
    await signIn('s1', 'u1');
    await signIn('s1', 'u2');
    await signIn('s2', 'u1');

    await ctx.services.signOut(accounts.find('s1/u1')!);
    await ctx.services.signOut(accounts.find('s2/u1')!);
    expect(ctx.platform.pictures.removed, ['s2']);

    // The server ended it, so they can still come back.
    await accounts.expire('s1u2');
    expect(ctx.platform.pictures.removed, ['s2']);
  });

  testWidgets('a picture that is damaged on the disk comes from the server again', (tester) async {
    final ctx = TestContext(tester, const {})..servePictures();
    await tester.runAsync(TestContext.loadRealText);
    final store = _DamagedPictures();
    final uri = Uri.parse('http://server/a');
    await tester.pumpWidget(
      Image(
        image: StoredPicture(uri, serverId: 's1', store: store),
      ),
    );
    await ctx.settlePictures();

    expect(store.dropped, [uri]);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
  });

  testWidgets('a picture that failed is asked for again once the server can be reached', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Items/Latest': [
        newFilm(
          1,
          extra: const {
            'ImageTags': {'Primary': 'tag'},
          },
        ),
      ],
    });
    final pictures = ctx.servePictures()..isDown = true;
    await ctx.start();
    await ctx.settlePictures();
    int asked() => pictures.requests.where((uri) => uri.path.contains('/m1/')).length;
    bool isShown() => tester.widgetList<RawImage>(find.byType(RawImage)).any((picture) => picture.image != null);
    expect((asked(), isShown()), (1, false));

    await ctx.settle(retryDelay);
    await ctx.settlePictures();
    expect((asked(), isShown()), (2, false));

    pictures.isDown = false;
    await ctx.settle(retryDelay);
    await ctx.settlePictures();
    expect(isShown(), isTrue);
    final all = asked();
    await ctx.settle(retryDelay * 2);
    expect(asked(), all);
    await ctx.finish();
  });
}
