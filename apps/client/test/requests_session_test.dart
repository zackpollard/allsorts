import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
