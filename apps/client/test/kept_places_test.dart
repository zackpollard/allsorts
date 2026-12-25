import 'package:client/components/places_bar.dart';
import 'package:client/screens/libraries_view.dart';
import 'package:client/screens/music/music_view.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';
import 'music_server.dart';

const _phone = Size(390, 844);

/// What the open place of the bar leaves to the others, which are kept as they were.
void main() {
  Future<void> open(TestContext ctx, String name) async {
    final place = find.descendant(of: find.byType(PlacesBar), matching: find.text(name));
    await ctx.fingers.tap(ctx.tester.getCenter(place));
    await ctx.settleMessages();
    await ctx.settle();
  }

  /// What the server is asked for while [act] goes on.
  Future<List<String>> askedDuring(TestContext ctx, Future<void> Function() act) async {
    ctx.server.requests.clear();
    await act();
    return [for (final ApiRequest(:method, :uri) in ctx.server.requests) '$method ${uri.path}'];
  }

  testWidgets('live TV loads once when it is opened again, whatever has happened to its recordings', (tester) async {
    for (final tab in [LiveTvTab.programmes, LiveTvTab.recordings, LiveTvTab.schedule, LiveTvTab.series]) {
      final server = LiveTvServer(tester);
      // It is over by the time that someone comes back.
      server.context.server.answers['GET $timersPath'] = newPage([
        newTimer(server, '2-0', extra: {'Status': 'InProgress'}),
      ]);
      final ctx = await server.open(tab: tab, phone: _phone);
      List<String> ofLiveTv(List<String> asked) => [...asked.where((path) => path.contains('/LiveTv/'))]..sort();
      final once = ofLiveTv(await askedDuring(ctx, () => server.say(SessionMessageType.timerCreated)));
      expect(once, isNotEmpty, reason: tab.name);
      await open(ctx, 'Home');

      final asked = await askedDuring(ctx, () async {
        await server.say(SessionMessageType.timerCreated);
        await server.pass(const Duration(hours: 1));
        await server.say(SessionMessageType.timerCancelled);
      });
      expect(ofLiveTv(asked), isEmpty, reason: tab.name);

      expect(ofLiveTv(await askedDuring(ctx, () => open(ctx, 'Live TV'))), once, reason: tab.name);
      await ctx.finish();
    }
  });

  testWidgets('what changes on the server is asked for in the open place, and in the others once they are opened', (
    tester,
  ) async {
    Map<String, Object?> view(String id, String name, String type) => {
      'Id': id,
      'Name': name,
      'Type': 'CollectionFolder',
      'CollectionType': type,
    };
    final ctx = TestContext(tester, {
      ...MusicServer().all(),
      'GET /UserViews': newPage([view('music', 'Music', 'music'), view('films', 'Films', 'movies')]),
    });
    await ctx.start(phone: _phone);
    for (final name in ['Libraries', 'Music', 'Search', 'Home']) {
      await open(ctx, name);
    }

    final asked = await askedDuring(ctx, () async {
      for (final id in ['m1', 'm2']) {
        ctx.session.library.markChanged(LibraryChange.marked({id}));
        await ctx.settle();
      }
      ctx.session.library.markChanged(const LibraryChange.content({'films'}));
      await ctx.settle();
    });
    expect(asked.toSet(), {'GET /UserItems/Resume', 'GET /Shows/NextUp', 'GET /UserViews', 'GET /Items/Latest'});

    final libraries = await askedDuring(ctx, () => open(ctx, 'Libraries'));
    expect(find.byType(LibrariesView), findsOneWidget);
    expect(libraries, ['GET /Items', 'GET /Items']);
    final music = await askedDuring(ctx, () => open(ctx, 'Music'));
    expect(find.byType(MusicView), findsOneWidget);
    expect(music, isNotEmpty);
    // Nothing has happened since.
    await open(ctx, 'Home');
    expect(await askedDuring(ctx, () => open(ctx, 'Music')), isEmpty);
    await ctx.finish();
  });
}
