import 'dart:async';

import 'package:client/components/load_view.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/row_list.dart';
import 'package:client/constants.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/downloads/here_view.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/home_view.dart';
import 'package:client/screens/libraries_view.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/pin_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'downloads_home.dart';
import 'harness.dart';

/// The app without its server, for someone who has something on their phone.
void main() {
  Future<void> tap(DownloadsHome home, Finder what) async {
    await home.ctx.fingers.tap(home.ctx.tester.getCenter(what.hitTestable().first));
    await home.ctx.settle();
  }

  String openPlace(WidgetTester tester) =>
      tester.widget<PlacesBar>(find.byType(PlacesBar)).places.singleWhere((place) => place.isOpen).label;

  /// The libraries are known from last time.
  Future<DownloadsHome> startAway(WidgetTester tester, {List<String> have = const ['film1', 'season']}) async {
    final home = DownloadsHome(tester)..have(have);
    if (have.isEmpty) {
      home.ctx.platform.store.values.clear();
    }
    home.ctx.server.isAway = true;
    await home.ctx.start(phone: DownloadsHome.phone, edges: DownloadsHome.edges);
    return home;
  }

  testWidgets('opens what is here within a second, and says that the server is away', (tester) async {
    final home = await startAway(tester);
    await home.ctx.settle(hereWait);
    expect(find.byType(HereView), findsOneWidget);
    expect(find.text('No connection to Home'), findsOneWidget);
    expect(find.byType(PictureRow), findsNWidgets(2));
    expect(openPlace(tester), 'Libraries');
    await home.finish();
  });

  testWidgets('a server that says nothing keeps nobody for longer either', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    home.ctx.server.isSilent = true;
    await home.ctx.start(phone: DownloadsHome.phone);
    await home.ctx.settle(hereWait + const Duration(milliseconds: 200));
    expect(find.byType(HereView), findsOneWidget);
    await home.finish();
  });

  testWidgets('it is found out as well when nobody knew at the start that something is here', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    home.ctx.platform.store.values.clear();
    home.ctx.server.isSilent = true;
    await home.ctx.start(phone: DownloadsHome.phone);
    await home.ctx.settle(downloadsDelay + hereWait + const Duration(milliseconds: 200));
    expect(find.byType(HereView), findsOneWidget);
    await home.finish();
  });

  testWidgets('a film plays from here, with its page', (tester) async {
    final home = await startAway(tester);
    await home.ctx.settle();
    await tap(home, find.text('The Film1'));
    expect(find.byType(DetailsScreen), findsOneWidget);
    await tap(home, find.text('Play'));
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(home.ctx.session.player.state.value.phase, QueuePhase.open);
    await home.ctx.back();
    await home.finish();
  });

  testWidgets('other places say what they need, and lead here', (tester) async {
    final home = await startAway(tester);
    await home.ctx.settle();
    await home.ctx.openPlace('Home');
    expect(find.text('Home needs your server. What is on this phone still plays.'), findsOneWidget);
    await tap(home, find.descendant(of: find.byType(ErrorPanel), matching: find.text('On this phone')));
    expect(find.byType(HereView), findsOneWidget);
    await home.ctx.back();

    await home.ctx.openPlace('Libraries');
    expect(find.byType(LibrariesView), findsOneWidget);
    await home.finish();
  });

  testWidgets('a search finds what is here', (tester) async {
    final home = await startAway(tester);
    await home.ctx.settle();
    await home.ctx.openPlace('Search');
    await tester.enterText(find.byType(EditableText), 'harb');
    await home.ctx.settle();
    expect(find.text('Harbour Lights'), findsWidgets);
    expect(find.text('The Film1'), findsNothing);
    await home.finish();
  });

  testWidgets('once the server is back everything is as before, and the page stays', (tester) async {
    final home = await startAway(tester);
    await home.ctx.settle();
    home.ctx.server.isAway = false;
    await home.ctx.settle(hereLookInterval + const Duration(seconds: 2));
    expect(find.byType(HereView), findsOneWidget);
    expect(find.text('No connection to Home'), findsNothing);
    expect(home.ctx.session.isWithoutServer.value, isFalse);

    await home.ctx.openPlace('Home');
    expect(find.byType(HomeView), findsOneWidget);
    expect(find.byType(ErrorPanel).hitTestable(), findsNothing);
    await home.finish();
  });

  group('what is watched meanwhile', () {
    const told = 'Your server hears of this once it can be reached.';
    late List<Object?> heard;

    Future<DownloadsHome> watch(WidgetTester tester) async {
      final home = await startAway(tester);
      heard = [];
      home.ctx.server.answers.addAll({
        'GET /GetUtcTime': {'ResponseTransmissionTime': '2014-02-01T00:00:00Z'},
        'GET /UserItems/film1/UserData': const {'Played': false},
        'POST /UserItems/film1/UserData': (ApiRequest request) {
          heard.add(request.body);
          return {'Played': true};
        },
      });
      await home.ctx.settle();
      expect(home.titles.waiting, everyElement(isFalse));
      await tap(home, find.text('The Film1'));
      expect(find.text(told), findsNothing);
      await home.ctx.session.library.setPlayed('film1', isPlayed: true);
      await home.ctx.settle();
      return home;
    }

    testWidgets('is told once the server is back, and until then the page says that it is not', (tester) async {
      final home = await watch(tester);
      expect(find.text(told), findsOneWidget);
      expect(home.titles.waiting.last, isTrue);
      expect(heard, isEmpty);

      home.ctx.server.isAway = false;
      await home.ctx.settle(hereLookInterval + const Duration(seconds: 2));
      expect(heard, hasLength(1));
      expect(home.titles.waiting.last, isFalse);
      expect(find.text(told), findsNothing);
      await home.finish();
    });

    testWidgets('is told when the device has a network, though nobody looks', (tester) async {
      final home = await watch(tester);
      hideApp(tester);
      await home.ctx.settle(const Duration(minutes: 1));
      home.titles.waiting.clear();
      home.titles.wake();
      await home.ctx.settle(const Duration(seconds: 2));
      expect(home.titles.waiting, [true]);
      expect(heard, isEmpty);

      home.titles.waiting.clear();
      final written = Completer<void>();
      home.ctx.platform.store.writing = written.future;
      home.ctx.server.isAway = false;
      home.titles.wake();
      await home.ctx.settle(const Duration(seconds: 2));
      expect(heard, hasLength(1));
      expect(home.titles.waiting, isEmpty, reason: 'the device may end the program right after that');

      written.complete();
      await home.ctx.settle();
      expect(home.titles.waiting.last, isFalse);
      showApp(tester);
      await home.finish();
    });
  });

  testWidgets('somebody can ask for it at once', (tester) async {
    final home = await startAway(tester);
    await home.ctx.settle();
    home.ctx.server.isAway = false;
    await tap(home, find.text('Try again'));
    expect(find.text('No connection to Home'), findsNothing);
    await home.finish();
  });

  testWidgets('a page that fails later leads to what is here as well', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    await home.start();
    home.ctx.server.isAway = true;
    openItem(tester.element(find.byType(HomeShell)), BaseItemDto(home.items['film2']!));
    await home.ctx.settle();
    expect(find.text("Can't reach your server"), findsOneWidget);
    expect(find.descendant(of: find.byType(ErrorPanel), matching: find.text('On this phone')), findsOneWidget);
    await home.finish();
  });

  testWidgets('so does a library, whose list can be tried again', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    await home.start();
    home.ctx.server.isAway = true;
    openItem(
      tester.element(find.byType(HomeShell)),
      const BaseItemDto({'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'}),
    );
    await home.ctx.settle();
    final list = find.byType(ListFailure);
    expect(find.descendant(of: list, matching: find.text("Can't reach your server")), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('Try again')), findsOneWidget);

    await tap(home, find.descendant(of: list, matching: find.text('On this phone')));
    expect(find.byType(HereView), findsOneWidget);
    await home.finish();
  });

  testWidgets('someone who has nothing here is told as ever', (tester) async {
    final home = await startAway(tester, have: const []);
    await home.ctx.settle(const Duration(seconds: 3));
    expect(find.byType(HereView), findsNothing);
    expect(find.text("Can't reach your server"), findsOneWidget);
    expect(find.text('On this phone'), findsNothing);
    await home.finish();
  });

  testWidgets('what someone with a PIN has nobody sees before it was entered', (tester) async {
    final before = DownloadsHome(tester);
    await before.ctx.begin(phone: DownloadsHome.phone);
    final accounts = before.ctx.services.accounts;
    await accounts.update(accounts.active.value!, (known) => known.copyWith(pin: () => '1234', isPinAlwaysAsked: true));
    await before.ctx.finish();

    final home = DownloadsHome(tester)..have(['film1']);
    home.ctx.platform.store.values.addAll(before.ctx.platform.store.values);
    home.ctx.server.isAway = true;
    await home.ctx.start(phone: DownloadsHome.phone, isSignedIn: false);
    await home.ctx.settle(const Duration(seconds: 2));
    expect(find.byType(PinScreen), findsOneWidget);
    expect(find.byType(HereView), findsNothing);
    expect(find.text('The Film1'), findsNothing);
    await home.finish();
  });
}
