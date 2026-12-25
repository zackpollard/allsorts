import 'package:client/components/button_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/lower_edge.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/playing_strip.dart';
import 'package:client/components/tabbed_view.dart';
import 'package:client/components/way_back.dart';
import 'package:client/screens/favorites_view.dart';
import 'package:client/screens/home_view.dart';
import 'package:client/screens/libraries_view.dart';
import 'package:client/screens/library_view.dart';
import 'package:client/screens/music/music_view.dart';
import 'package:client/screens/search_view.dart';
import 'package:client/screens/settings/settings_view.dart';
import 'package:client/screens/under_title.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _smallPhone = Size(360, 640);
const _lying = Size(844, 390);
const _tablet = Size(820, 1180);

Map<String, Object?> _view(String id, String name, String type) => {
  'Id': id,
  'Name': name,
  'Type': 'CollectionFolder',
  'CollectionType': type,
};

final _films = _view('films', 'Films', 'movies');
final _series = _view('series', 'Series', 'tvshows');
final _tv = _view('tv', 'Live TV', 'livetv');
final _music = _view('music', 'Music', 'music');

Map<String, Object?> _having(List<Map<String, Object?>> views) => {'GET /UserViews': newPage(views)};

/// Enough of them for a page that scrolls.
final _many = [for (var i = 0; i < 30; i++) _view('lib$i', 'Library $i', 'movies')];

void main() {
  final bar = find.byType(PlacesBar);
  Finder place(String label) => find.descendant(of: bar, matching: find.text(label));

  List<String> placesIn(WidgetTester tester) => [for (final place in tester.widget<PlacesBar>(bar).places) place.label];
  String openIn(WidgetTester tester) =>
      tester.widget<PlacesBar>(bar).places.where((place) => place.isOpen).map((place) => place.label).join(', ');

  Future<TestContext> open(
    WidgetTester tester, {
    List<Map<String, Object?>>? views,
    Size phone = _phone,
    Map<String, Object?> answers = const {},
    double textScale = 1,
  }) async {
    final ctx = TestContext(tester, {
      ...songAnswers,
      ..._having(views ?? [_films, _series, _tv, _music]),
      ...answers,
    });
    await ctx.start(phone: phone, textScale: textScale);
    return ctx;
  }

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settleMessages();
    await ctx.settle();
  }

  group('the places', () {
    testWidgets('are five in a bar at the foot of a phone, and down the side of one that lies', (tester) async {
      for (final (size, isRail) in [(_phone, false), (_smallPhone, false), (_lying, true)]) {
        final ctx = await open(tester, phone: size);

        expect(placesIn(tester), ['Home', 'Libraries', 'Live TV', 'Search', 'Zed']);
        expect(openIn(tester), 'Home');
        final area = tester.getRect(bar);
        expect(isRail ? area.right : size.height - area.top, lessThan(90));
        expect(isRail ? area.height : area.width, greaterThan(size.shortestSide - 40));
        expectTargets(tester);
        await ctx.finish();
      }
    });

    testWidgets('are said above a page by a bar at its foot, and beside it by one down its side', (tester) async {
      for (final (size, names) in [(_phone, 2), (_lying, 1)]) {
        final ctx = await open(tester, phone: size, views: [_films, _music]);
        await tap(ctx, place('Music'));

        expect(find.text('Music'), findsNWidgets(names));
        expect(tester.getRect(find.byType(ButtonRow).first).top, names == 1 ? lessThan(20) : greaterThan(60));
        await ctx.finish();
      }
    });

    testWidgets('stand in a line at the top of a tablet, a wide window and a TV, all of them', (tester) async {
      for (final (phone, window) in [(_tablet, null), (null, const Size(1280, 800)), (null, null)]) {
        final ctx = TestContext(tester, _having([_films, _tv]));
        await ctx.start(phone: phone, window: window);

        expect(bar, findsNothing);
        final row = tester.widgetList<ButtonRow>(find.byType(ButtonRow)).singleWhere((row) => row.isQuiet);
        expect(
          [for (final action in row.actions) action.label],
          ['Switch person', 'Search', 'Home', 'Films', 'Live TV', 'Favourites', 'Settings'],
        );
        await ctx.finish();
      }
    });

    testWidgets('are in a bar in a small window of a computer, where keys get to all of them', (tester) async {
      final ctx = TestContext(tester, _having([_films, _tv]));
      await ctx.start(window: const Size(480, 700));
      expect(placesIn(tester), ['Home', 'Libraries', 'Live TV', 'Search', 'Zed']);

      await ctx.press([up, right, select]);

      expect(openIn(tester), 'Libraries');
      await ctx.press([down, down, select]);
      expect(find.byType(FavoritesView), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('stay where they are when the window is made larger and smaller', (tester) async {
      final ctx = await open(tester, views: [_films, _music]);
      await tap(ctx, place('Music'));
      final view = tester.state(find.byType(TabbedView));

      tester.view.physicalSize = _tablet;
      await ctx.settle();
      expect(bar, findsNothing);
      expect(tester.state(find.byType(TabbedView)), view);
      tester.view.physicalSize = _phone;
      await ctx.settle();

      expect(openIn(tester), 'Music');
      expect(tester.state(find.byType(TabbedView)), view);
      await ctx.finish();
    });

    testWidgets('lead home from Libraries when there is a line, which has no such place', (tester) async {
      final ctx = await open(tester);
      await tap(ctx, place('Libraries'));

      tester.view.physicalSize = _tablet;
      await ctx.settle();

      expect(find.byType(HomeView), findsOneWidget);
      expect(find.byType(LibrariesView), findsNothing);
      await ctx.finish();
    });

    testWidgets('light Libraries for a library that has no place in the bar', (tester) async {
      final ctx = await open(tester, phone: _tablet);
      await tap(ctx, find.text('Films'));

      tester.view.physicalSize = _phone;
      await ctx.settle();

      expect(find.byType(LibraryView), findsOneWidget);
      expect(openIn(tester), 'Libraries');
      await tap(ctx, place('Libraries'));
      expect(find.byType(LibrariesView), findsOneWidget);
      expect(find.byType(LibraryView), findsNothing);
      await ctx.finish();
    });

    testWidgets('are whole with very large texts', (tester) async {
      final ctx = await open(tester, phone: _smallPhone, textScale: 2);
      await tap(ctx, place('Libraries'));

      expectTargets(tester);
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });

    testWidgets('are followed from another device too', (tester) async {
      final ctx = await open(tester);

      ctx.session.places.add(Place.settings);
      await ctx.settle();
      expect(find.byType(SettingsView), findsOneWidget);
      expect(find.widgetWithText(TitleAbove, 'Settings'), findsOneWidget);
      ctx.session.places.add(Place.home);
      await ctx.settle();

      expect(find.byType(SettingsView), findsNothing);
      expect(openIn(tester), 'Home');
      await ctx.finish();
    });
  });

  group('the third place', () {
    for (final (reason, views, expected) in [
      ('is music without TV', [_films, _music], 'Music'),
      ('is the first library without either', [_series, _films], 'Series'),
    ]) {
      testWidgets(reason, (tester) async {
        final ctx = await open(tester, views: views);
        expect(placesIn(tester), ['Home', 'Libraries', expected, 'Search', 'Zed']);
        await ctx.finish();
      });
    }

    testWidgets('is left out on a server without libraries', (tester) async {
      final ctx = await open(tester, views: const []);
      expect(placesIn(tester), ['Home', 'Libraries', 'Search', 'Zed']);
      await tap(ctx, place('Libraries'));
      expect(find.text('Favourites'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is chosen by holding it, and the open page of the one before is gone then', (tester) async {
      final ctx = await open(tester, views: [_films, _series, _music]);
      await tap(ctx, place('Music'));

      await ctx.fingers.hold(tester.getCenter(place('Music')));
      await ctx.settle();
      expect(ctx.choices, ['Films', 'Series', 'Music']);
      expect(tester.widget<OptionList<String?>>(find.byType(OptionList<String?>)).selected, 'music');
      await tap(ctx, find.descendant(of: find.byType(OptionList<String?>), matching: find.text('Films')));

      expect(placesIn(tester), ['Home', 'Libraries', 'Films', 'Search', 'Zed']);
      expect(ctx.session.preferences.thirdPlace.value, 'films');
      await tap(ctx, place('Films'));
      expect(find.byType(LibraryView), findsOneWidget);
      expect(find.widgetWithText(TitleAbove, 'Films'), findsOneWidget);
      expect(find.byType(BackArrow), findsNothing);
      expect(find.byType(MusicView, skipOffstage: false), findsNothing);
      await ctx.finish();
    });

    testWidgets('is chosen in the settings of home too, where there is a bar', (tester) async {
      for (final size in [_phone, _tablet]) {
        final ctx = await open(tester, phone: size);
        ctx.session.places.add(Place.settings);
        await ctx.settle();
        await tap(ctx, find.descendant(of: find.byType(SettingsView), matching: find.text('Home')).first);
        final row = find.text('Library in the bar');
        if (size == _tablet) {
          expect(row, findsNothing);
          await ctx.finish();
          continue;
        }

        expect(find.text('Live TV'), findsOneWidget);
        await tap(ctx, row);
        await tap(ctx, find.descendant(of: find.byType(OptionList<String?>), matching: find.text('Music')));
        expect(find.text('Music'), findsOneWidget);
        await ctx.back();

        expect(placesIn(tester), ['Home', 'Libraries', 'Music', 'Search', 'Zed']);
        await ctx.finish();
      }
    });

    testWidgets('is another one when it is gone from the server, and who is there goes home', (tester) async {
      final ctx = await open(tester, views: [_films, _series, _music]);
      await tap(ctx, place('Music'));

      ctx.server.answers.addAll(_having([_films, _series]));
      ctx.session.library.markChanged();
      await ctx.settle();

      expect(placesIn(tester), ['Home', 'Libraries', 'Films', 'Search', 'Zed']);
      expect(openIn(tester), 'Home');
      expect(find.byType(HomeView), findsOneWidget);
      await ctx.finish();
    });
  });

  group('an open place', () {
    testWidgets('is as it was left when someone comes back to it', (tester) async {
      final ctx = await open(tester, views: _many);
      await tap(ctx, place('Libraries'));
      await ctx.fingers.pull(const Offset(200, 600), const Offset(200, 200));
      await ctx.settle();
      final top = tester.getRect(find.text('Library 9').last).top;

      await tap(ctx, place('Home'));
      expect(find.byType(LibrariesView), findsNothing);
      final counted = ctx.server.to('/Items').length;
      await tap(ctx, place('Libraries'));

      expect(tester.getRect(find.text('Library 9').last).top, top);
      expect(ctx.server.to('/Items'), hasLength(counted));
      await ctx.finish();
    });

    testWidgets('goes to its top when it is pressed again, and is loaded again from there', (tester) async {
      final ctx = await open(tester, views: _many);
      final film = find.byType(ItemCard).first;
      final top = tester.getRect(film).top;
      await ctx.fingers.pull(const Offset(200, 600), const Offset(200, 200));
      await ctx.settle();
      expect(tester.getRect(film).top, lessThan(top));
      int asked() => ctx.server.to('/UserItems/Resume').length;
      final before = asked();

      await tap(ctx, place('Home'));
      expect(tester.getRect(film).top, top);
      expect(asked(), before);
      await tap(ctx, place('Home'));

      expect(asked(), greaterThan(before));
      expect(tester.getRect(film).top, top);
      await ctx.finish();
    });

    testWidgets('has an empty field when Search is pressed again', (tester) async {
      final ctx = await open(tester);
      await tap(ctx, place('Search'));
      tester.testTextInput.enterText('harbour');
      await ctx.settle();
      expect(find.text('harbour'), findsWidgets);
      await tap(ctx, place('Home'));
      await tap(ctx, place('Search'));
      expect(find.text('harbour'), findsWidgets);

      await tap(ctx, place('Search'));

      expect(find.byType(SearchView), findsOneWidget);
      expect(find.text('harbour'), findsNothing);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      await ctx.finish();
    });

    testWidgets('is left for home by Back, whichever it is', (tester) async {
      final ctx = await open(tester, views: [_films, _music]);
      for (final label in ['Libraries', 'Music', 'Search']) {
        await tap(ctx, place(label));
        expect(openIn(tester), label);

        await ctx.back();

        expect(openIn(tester), 'Home', reason: label);
        expect(ctx.platform.exits, 0);
      }
      await ctx.finish();
    });

    testWidgets('does not ask for what is missing while another one is in front', (tester) async {
      final ctx = await open(tester, answers: {'GET /UserItems/Resume': const ServerUnreachable('')});
      int asked() => ctx.server.to('/UserItems/Resume').length;
      await tap(ctx, place('Libraries'));
      final before = asked();

      await ctx.settle(const Duration(seconds: 20));
      expect(asked(), before);
      await tap(ctx, place('Home'));
      await ctx.settle(const Duration(seconds: 5));

      expect(asked(), greaterThan(before));
      await ctx.finish();
    });
  });

  testWidgets('there is one lower edge on the first page, with the music above the places', (tester) async {
    for (final size in [_phone, _lying]) {
      final ctx = await open(tester, phone: size);
      await ctx.playSongs(1);
      await ctx.back();

      expect(find.byType(LowerEdge), findsOneWidget);
      final strip = tester.getRect(find.byType(PlayingStrip));
      final places = tester.getRect(bar);
      expect(strip.overlaps(places), isFalse);
      expect(size == _phone ? strip.bottom < places.top : strip.left > places.right, isTrue);
      await tap(ctx, place('Libraries'));
      expect(find.byType(PlayingStrip), findsOneWidget);
      expectTargets(tester);
      await ctx.finish();
    }
  });

  group('Libraries', () {
    final counts = {
      'GET /Items': (ApiRequest request) =>
          newPage(const [], total: request.uri.queryParameters['parentId'] == 'films' ? 1412 : 1),
    };

    testWidgets('has all of them in their order, with how much is in them', (tester) async {
      final ctx = await open(tester, answers: counts);
      await tap(ctx, place('Libraries'));

      expect(
        [for (final card in tester.widgetList<ItemCard>(find.byType(ItemCard))) card.item.name],
        ['Films', 'Series', 'Live TV', 'Music'],
      );
      expect(find.text('1,412'), findsOneWidget);
      expect(find.text('1 album'), findsOneWidget);
      expect(find.text('Discover'), findsNothing);
      expectTargets(tester);
      await ctx.finish();
    });

    testWidgets('has two side by side on the smallest phone, and more in a lying one', (tester) async {
      for (final (size, columns) in [(_smallPhone, 2), (_phone, 2), (_lying, 3)]) {
        final ctx = await open(tester, phone: size);
        await tap(ctx, place('Libraries'));
        final tops = [
          for (final card in find.byType(ItemCard).evaluate())
            (card.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
        ];
        expect(tops.where((top) => top == tops.first), hasLength(columns), reason: '$size');
        await ctx.finish();
      }
    });

    testWidgets('opens a library as a page over it, and is there again after it', (tester) async {
      final ctx = await open(tester);
      await tap(ctx, place('Libraries'));

      await tap(ctx, find.text('Series').last);
      expect(find.byType(LibraryView), findsOneWidget);
      expect(bar, findsNothing);
      await tap(ctx, find.byType(BackArrow));

      expect(find.byType(LibrariesView), findsOneWidget);
      expect(openIn(tester), 'Libraries');
      await ctx.finish();
    });

    testWidgets('loads all of it again when it is pulled down', (tester) async {
      final ctx = await open(tester);
      await tap(ctx, place('Libraries'));
      ctx.server.answers.addAll({
        ..._having([_films, _series, _tv, _music, _view('books', 'Books', 'books')]),
        ...counts,
      });

      await ctx.fingers.pull(const Offset(200, 200), const Offset(200, 500));
      await ctx.settle();

      expect(find.text('Books'), findsWidgets);
      expect(find.text('1,412'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is there without numbers when the server gives none', (tester) async {
      final ctx = await open(tester, answers: {'GET /Items': const RequestRejected(500, '/Items')});
      await tap(ctx, place('Libraries'));

      expect(find.byType(ItemCard), findsNWidgets(4));
      expect(ctx.logger.errors.where((error) => error.contains('library')), isEmpty);
      await ctx.finish();
    });
  });
}
