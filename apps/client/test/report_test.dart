import 'package:client/components/qr_view.dart';
import 'package:client/constants.dart';
import 'package:client/logger.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _path = '/ClientLog/Document';

void main() {
  testWidgets('About hands the server a report without anything secret, and names it', (tester) async {
    final ctx = TestContext(tester, {
      'POST $_path': {'FileName': 'upload_Everyfin_0.1.0_20261222201403_9f1c3a0b7d5e4c1f8a2b6d7e9c0a1b2c.log'},
      'GET /System/Info/Public': {'Id': 's1', 'Version': '12.4.0'},
    });
    await ctx.start();
    ctx.journal.add('No answer from http://nas:8096');
    ctx.services.accounts.addressesOf('s1')!.moveTo(Uri.parse('http://nas:8096'));
    ctx.journal.add('Loading failed for t1, address = nas');
    await ctx.openSettings('About Everyfin');

    await ctx.choose('Send a report');

    final report = (ctx.server.to(_path).single.body! as PlainText).text;
    expect(report, startsWith('Everyfin '));
    expect(report, contains('with Jellyfin 12.4.0\n'));
    expect(report, contains(' No answer from http://server:8096\n'));
    expect(report, endsWith(' Loading failed for …, address = server'));
    expect(
      find.text(
        'Whoever runs it finds it in the dashboard, under Logs: upload_Everyfin_0.1.0_20261222201403_9f1c3a0b7d5e4c1f8a2b6d7e9c0a1b2c.log',
      ),
      findsOneWidget,
    );
    await ctx.shoot('report_sent');
    await ctx.press([select]);
    expect(find.text('Licences'), findsOneWidget);
    expect(tester.widget<QrView>(find.byType(QrView)).address, 'https://$sourceAddress');
    await ctx.shoot('about');
    await ctx.finish();
  });

  testWidgets('a report does not name a server that everyone has left', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    ctx.services.accounts.addressesOf('s1')!.moveTo(Uri.parse('http://films.example.org'));

    await ctx.session.signOut();
    ctx.journal.add('Server did not end the session: address = films.example.org, t1');

    expect('${ctx.journal}', endsWith(' Server did not end the session: address = server, …'));
    await ctx.finish();
  });

  testWidgets('says so when the server takes no reports', (tester) async {
    final ctx = TestContext(tester, {
      'POST $_path': 403,
      'GET /System/Info/Public': {'Id': 's1'},
    });
    await ctx.start();
    await ctx.openSettings('About Everyfin');

    await ctx.choose('Send a report');

    expect(find.text('This server takes no reports'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a page nobody can explain offers one, and a server that is away does not', (tester) async {
    final ctx = TestContext(tester, {'GET /UserViews': 500});
    await ctx.start();
    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.text('Send a report'), findsOneWidget);
    await ctx.shoot('error_report');

    ctx.server.answers['GET /UserViews'] = const ServerUnreachable('off');
    await ctx.press([select]);

    expect(find.text('Send a report'), findsNothing);
    await ctx.finish();
  });

  testWidgets('so does a video that does not play', (tester) async {
    final ctx = TestContext(tester, {'POST /Items/m1/PlaybackInfo': 500});
    await ctx.start();

    await ctx.play(newFilm(1));

    expect(find.text("This video can't be played"), findsOneWidget);
    expect(find.text('Send a report'), findsOneWidget);
    await ctx.shoot('error_player');
    await ctx.finish();
  });

  group('ClientLogger', () {
    test('keeps what it is told for a report', () {
      final sut = ClientLogger()
        ..debug('one')
        ..error('two', const ServerUnreachable('off'));

      expect('${sut.journal}'.split('\n').map((line) => line.replaceFirst(RegExp(r'^\S+T\S+ '), '')), [
        'one',
        'ERROR two',
        'Server unreachable: off',
      ]);
    });

    test('mentions pictures that were slow', () {
      FrameTiming newFrame(int milliseconds, {int waited = 0, int built = 0}) => FrameTiming(
        vsyncStart: 0,
        buildStart: waited * 1000,
        buildFinish: (waited + built) * 1000,
        rasterStart: (waited + built) * 1000,
        rasterFinish: milliseconds * 1000,
        rasterFinishWallTime: 0,
      );
      final sut = ClientLogger()..noteFrames([newFrame(16), newFrame(99)]);
      expect('${sut.journal}', isEmpty);

      sut.noteFrames([newFrame(120), newFrame(16), newFrame(240, waited: 200, built: 10), newFrame(110)]);

      expect('${sut.journal}', endsWith(' 3 of 4 pictures were slow, up to 240 ms (waited 200, built 10, drawn 30)'));
    });
  });
}
