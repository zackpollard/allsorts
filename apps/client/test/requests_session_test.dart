import 'package:client/components/artwork_image.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/stored_picture.dart';
import 'package:client/screens/home_view.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'seerr_server.dart';

void main() {
  testWidgets('without Seerr nobody asks for it', (tester) async {
    final ctx = TestContext(tester, newSeerrAnswers());

    await ctx.start();

    expect(ctx.askedSeerr, isEmpty);
    expect(ctx.server.requests.where((request) => request.uri.port == seerrPort), isEmpty);
    await ctx.finish();
  });

  testWidgets('signing out ends the session there, and leaves nothing here', (tester) async {
    final ctx = TestContext(tester, newSeerrAnswers());
    await ctx.connectSeerr();
    await ctx.start();
    expect(ctx.session.seerr.state.value, SeerrState.on);

    await ctx.session.signOut();
    await ctx.settle();

    expect(ctx.server.to('/api/v1/auth/logout').single.headers['Cookie'], 'connect.sid=session');
    expect(ctx.platform.store.read('requests/s1'), isNull);
    expect(ctx.platform.store.read('s1/u1/requests'), isNull);
    await ctx.finish();
  });

  testWidgets('a report says neither where it is nor who is signed in', (tester) async {
    final ctx = TestContext(tester, newSeerrAnswers());
    await ctx.start();
    await ctx.session.seerr.connect(Uri.parse('http://films.example.org:5055'));
    ctx.journal.add('No answer from films.example.org, session');
    expect('${ctx.journal}', endsWith(' No answer from server, …'));

    await ctx.session.signOut();

    expect('${ctx.journal}', endsWith(' No answer from server, …'));
    await ctx.finish();
  });

  testWidgets('pictures of what is not in the library come from there', (tester) async {
    final ctx = TestContext(tester, newSeerrAnswers());
    await ctx.connectSeerr();
    await ctx.start();
    await ctx.session.seerr.prepare();
    final context = tester.element(find.byType(HomeView));
    StoredPicture pictureOf(String itemId) =>
        artworkProvider(
              context,
              Artwork(itemId: itemId, type: ImageType.primary, tag: 'a.jpg'),
              // Drawn at 1.6 times the size.
              200,
            )
            as StoredPicture;

    final (outside, ours) = (pictureOf('tmdb-film-603'), pictureOf('m1'));
    expect('${outside.uri}', '$seerrAddress/imageproxy/tmdb/t/p/w342/a.jpg');
    expect('${ours.uri}', startsWith('http://server/Items/m1/Images/Primary'));
    // The server may be at another address by now, and only its own pictures move with it.
    expect((outside.isOutside, ours.isOutside), (true, false));
    await ctx.finish();
  });

  testWidgets('says why, and which of the two is away', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    for (final reason in Refusal.values) {
      expect(describeError(SeerrRefused(reason)), isNot('Something went wrong'), reason: reason.name);
    }
    expect(describeError(const SeerrUnreachable('silent')), "Can't reach the service for requests");
    expect(describeError(const ServerUnreachable('silent')), "Can't reach your server");
    await ctx.finish();
  });
}
