import 'dart:async';

import 'package:client/components/button_tiles.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/screens/downloads/take_along.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'downloads_home.dart';
import 'harness.dart';

/// Taking a title along: at once where there is nothing to choose or to know, and else by a sheet.
void main() {
  Future<void> open(DownloadsHome home, String id) async {
    openItem(home.ctx.tester.element(find.byType(HomeShell, skipOffstage: false)), BaseItemDto(home.items[id]!));
    await home.ctx.settle();
  }

  Finder tile(String word) =>
      find.byWidgetPredicate((widget) => widget is ButtonTile && widget.label == word).hitTestable();

  Future<void> tap(DownloadsHome home, Finder what) async {
    await home.ctx.fingers.tap(home.ctx.tester.getCenter(what.hitTestable().first));
    await home.ctx.settle();
  }

  /// Every line of the sheet, and its button.
  ({Map<String, String?> rows, String? button}) sheet(DownloadsHome home) => (
    rows: {
      for (final row in home.ctx.tester.widgetList<OptionRow>(find.byType(OptionRow)))
        row.option.label: row.option.detail,
    },
    button: home.ctx.tester.widgetList<BroadButton>(find.byType(BroadButton)).lastOrNull?.label,
  );

  testWidgets('one tap is enough for a film with one file that plays here', (tester) async {
    final home = DownloadsHome(tester);
    await home.start();
    await open(home, 'film1');
    await tap(home, tile('Download'));

    expect(find.text('On its way'), findsWidgets);
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.here.titles.single.id, 'film1');
    expect(tile('On this phone'), findsOneWidget);
    expect(home.titles.asks, 1);
    await home.finish();
  });

  group('a film in two versions', () {
    final film = newTitle(
      'twice',
      extra: {
        'MediaSources': [newFile('twice', name: '1080p'), newFile('large', name: '4K', size: 9000000)],
      },
    );

    testWidgets('lets someone choose, and says how large each is', (tester) async {
      final home = DownloadsHome(tester, films: [film]);
      await home.start();
      await open(home, 'twice');
      await tap(home, tile('Download'));
      expect(sheet(home).rows, {
        '1080p': '4 MB · English · as it is on your server',
        '4K': '9 MB · English · as it is on your server',
        'Quality': 'As it is on your server · H.264 · 1080p',
      });
      expect(sheet(home).button, 'Download 4 MB');
      expect(find.textContaining('Subtitles come along.'), findsOneWidget);

      await tap(home, find.text('4K'));
      expect(sheet(home).button, 'Download 9 MB');
      await tap(home, find.text('Download 9 MB'));
      await home.ctx.settle(const Duration(seconds: 2));
      expect(home.here.findFile('twice')?.source.id, 'large');
      expect(find.byType(OptionRow), findsNothing);
      await home.finish();
    });

    testWidgets('is reached by keys as well', (tester) async {
      final home = DownloadsHome(tester, films: [film]);
      await home.start();
      await open(home, 'twice');
      await tap(home, tile('Download'));
      await home.ctx.press([up, up, down, down, down, select]);
      await home.ctx.settle(const Duration(seconds: 2));
      expect(home.here.hasTitle('twice'), isTrue);
      await home.finish();
    });
  });

  group('on mobile data', () {
    Future<DownloadsHome> start(WidgetTester tester) async {
      final home = DownloadsHome(tester);
      home.ctx.platform.network = FakeNetwork()..way.value = (kind: NetworkKind.costly, id: 'mobile');
      home.titles.isLineCostly = true;
      await home.start();
      await open(home, 'film1');
      await tap(home, tile('Download'));
      return home;
    }

    testWidgets('nothing comes before somebody has said so', (tester) async {
      final home = await start(tester);
      expect(sheet(home).rows, {'Quality': 'As it is on your server · H.264 · 1080p', 'Only over Wi-Fi': 'On'});
      expect(find.text('It waits until you are on Wi-Fi.'), findsOneWidget);

      await tap(home, find.text('Download 4 MB'));
      await home.ctx.settle(const Duration(seconds: 2));
      expect(home.titles.source.asked, isEmpty);
      expect(home.here.sumUp(home.here.wishes.single).problem, FetchProblem.costlyNetwork);
      await home.finish();
    });

    testWidgets('it does once that holds for all, and stops when it does not any more', (tester) async {
      final home = await start(tester);
      await tap(home, find.text('Download 4 MB'));
      await home.ctx.settle(const Duration(seconds: 2));
      expect(home.titles.source.asked, isEmpty);

      final held = Completer<void>();
      home.titles.source.hold = () => held.future;
      home.ctx.services.preferences.downloadsMayCost.value = true;
      await home.ctx.settle(const Duration(seconds: 2));
      expect((home.titles.told.last!.isRunning, home.titles.told.last!.mayCost), (true, true));

      home.ctx.services.preferences.downloadsMayCost.value = false;
      held.complete();
      await home.ctx.settle(const Duration(seconds: 2));
      expect((home.titles.told.last!.detail, home.titles.told.last!.mayCost), ('Waits for Wi-Fi', false));
      expect(home.here.titles, isEmpty);
      await home.finish();
    });

    testWidgets('it does once somebody has', (tester) async {
      final home = await start(tester);
      await tap(home, find.text('Only over Wi-Fi'));
      expect(sheet(home).rows['Only over Wi-Fi'], 'Off');
      expect(find.text('It waits until you are on Wi-Fi.'), findsNothing);

      await tap(home, find.text('Download 4 MB'));
      await home.ctx.settle(const Duration(seconds: 2));
      expect(home.here.titles.single.id, 'film1');
      await home.finish();
    });
  });

  testWidgets('says of an album nothing of subtitles, nor of room where nothing can come', (tester) async {
    final home = DownloadsHome(tester);
    await home.start();
    await open(home, 'album');
    await tap(home, tile('Download'));

    expect(find.text('2 of 2 are left out.'), findsOneWidget);
    expect(find.textContaining('free here'), findsNothing);
    expect(find.textContaining('Subtitles'), findsNothing);
    await home.finish();
  });

  testWidgets('what is here has a word that fits a narrow phone, beside the others', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    await home.start(phone: const Size(360, 640));
    await open(home, 'film1');

    expect(tile('On this phone'), findsOneWidget);
    expect(find.byType(ButtonTile), findsNWidgets(4));
    await home.finish();
  });

  testWidgets('says when there is not enough room', (tester) async {
    final home = DownloadsHome(tester);
    home.titles.folder.space = roomToKeep + 2000000;
    await home.start();
    await open(home, 'film1');
    await tap(home, tile('Download'));
    expect(find.text('Only 2 MB are free here, so it waits until there is room.'), findsOneWidget);

    await tap(home, find.text('Download 4 MB'));
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.here.sumUp(home.here.wishes.single).problem, FetchProblem.noRoom);
    await home.finish();
  });

  testWidgets('offers nothing for a film that cannot come', (tester) async {
    final home = DownloadsHome(tester, films: [newTitle('odd', codec: 'odd')]);
    await home.start();
    await open(home, 'odd');
    await tap(home, tile('Download'));
    expect(find.textContaining("This phone can't play it"), findsOneWidget);
    expect(find.byType(BroadButton).hitTestable(), findsNothing);
    await home.finish();
  });

  testWidgets('says why nothing is known, and asks again', (tester) async {
    final home = DownloadsHome(tester);
    await home.start();
    await open(home, 'film1');
    final answer = home.ctx.server.answers['GET /Items'];
    home.ctx.server.answers['GET /Items'] = 500;
    await tap(home, tile('Download'));
    expect(find.text('Try again'), findsOneWidget);

    home.ctx.server.answers['GET /Items'] = answer;
    await tap(home, find.text('Try again'));
    expect(sheet(home).button, 'Download 4 MB');
    await home.finish();
  });

  testWidgets('is not offered to someone whom the server does not let', (tester) async {
    final home = DownloadsHome(
      tester,
      answers: {
        'GET /Users/Me': {
          'Id': 'u1',
          'Name': 'Zed',
          'Policy': {'EnableContentDownloading': false},
        },
      },
    );
    await home.start();
    await open(home, 'film1');
    expect(find.text('Download'), findsNothing);
    await home.finish();
  });

  testWidgets('of a series there is a season, or always the next ones', (tester) async {
    final home = DownloadsHome(tester);
    await home.start();
    await open(home, 'series');
    await tap(home, tile('Download'));
    expect(sheet(home).rows, {'Always the next 3 episodes': 'They move on as you watch', 'Season 1': '2 episodes'});

    await tap(home, find.widgetWithText(OptionRow, 'Season 1'));
    await home.ctx.settle(const Duration(seconds: 2));
    expect(home.here.titles.map((title) => title.id), ['e1', 'e2']);
    await home.finish();
  });

  testWidgets('of a series chosen among others the next ones come, once somebody has heard that', (tester) async {
    final home = DownloadsHome(tester);
    await home.start();
    final chosen = [
      for (final id in ['film1', 'series']) BaseItemDto(home.items[id]!),
    ];
    final isComing = takeAlong(tester.element(find.byType(HomeShell)), chosen);
    await home.ctx.settle(const Duration(seconds: 1));
    expect(find.text('Of a series, always the next 3 episodes come along.'), findsOneWidget);
    expect(home.here.wishes, isEmpty);

    await tap(home, find.byType(BroadButton));
    expect(await isComing, isTrue);
    expect(home.here.wishes.map((wish) => (wish.kind, wish.item.id)), [
      (DownloadKind.title, 'film1'),
      (DownloadKind.next, 'series'),
    ]);
    await home.finish();
  });

  testWidgets('goes away again once somebody has said so twice', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    await home.start();
    await open(home, 'film1');
    await tap(home, tile('On this phone'));
    expect(find.text('Remove The Film1 from this phone?'), findsOneWidget);
    await tap(home, find.text('Cancel'));
    expect(home.here.titles, hasLength(1));

    await tap(home, tile('On this phone'));
    await tap(home, find.text('Remove'));
    expect(home.here.wishes, isEmpty);
    expect(home.titles.folder.files, isEmpty);
    expect(tile('Download'), findsOneWidget);
    await home.finish();
  });

  testWidgets('an episode that came with its season goes by itself', (tester) async {
    final home = DownloadsHome(tester)..have(['season']);
    await home.start();
    await open(home, 'e1');
    await tap(home, tile('On this phone'));
    await tap(home, find.text('Remove'));
    expect(home.here.titles.single.id, 'e2');
    await home.finish();
  });
}
