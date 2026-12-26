import 'package:client/components/hand_button.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/play_picture.dart';
import 'package:client/components/row_list.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/downloads/here_sign.dart';
import 'package:client/screens/downloads/here_view.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/under_title.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'downloads_home.dart';
import 'fingers.dart';
import 'harness.dart';

/// The page On this phone, and the ways to it.
void main() {
  Future<void> tap(DownloadsHome home, Finder what) async {
    await home.ctx.fingers.tap(home.ctx.tester.getCenter(what.hitTestable().first));
    await home.ctx.settle();
  }

  Future<void> openPage(DownloadsHome home) async {
    openHere(home.ctx.tester.element(find.byType(HomeShell, skipOffstage: false)));
    await home.ctx.settle();
  }

  Map<String, String?> rows(DownloadsHome home) => {
    for (final row in home.ctx.tester.widgetList<PictureRow>(find.byType(PictureRow))) row.title: row.detail,
  };

  testWidgets('has all that is here, by what it belongs to, and what is on its way', (tester) async {
    final home = DownloadsHome(tester)
      ..have(['film1', 'season', 'album', 'film2'], missing: {'film2', 'e2'}, isPaused: true);
    await home.start();
    await openPage(home);

    expect(find.text('On this phone'), findsOneWidget);
    expect(find.text('16 MB here'), findsOneWidget);
    expect(find.text('61 of 128 GB free'), findsOneWidget);
    expect(find.text('On their way'), findsOneWidget);
    expect(rows(home), {
      'The Film2': 'Paused',
      'Harbour Lights · Season 1': '1 of 2 · Paused',
      'Harbour Lights': '1 episode · 4 MB · H.264 · 1080p',
      'The Film1': '4 MB · H.264 · 1080p',
      'Small Rooms': '2 songs · 8 MB · AAC',
    });
    expectTargets(tester);
    await home.finish();
  });

  testWidgets('has its name in whole with large texts, and keeps it above the list', (tester) async {
    final home = DownloadsHome(tester)..have(['film1', 'film2', 'season', 'album']);
    await home.start(textScale: 1.3);
    await openPage(home);
    final title = find.descendant(of: find.byType(TitleAbove), matching: find.text('On this phone'));
    final words = find.descendant(of: title, matching: find.byType(RichText));
    expect(tester.renderObject<RenderParagraph>(words).didExceedMaxLines, isFalse);

    await home.ctx.fingers.pull(const Offset(200, 600), const Offset(200, 300));
    await home.ctx.settle();
    expect(tester.getRect(find.byType(Scrollable).hitTestable().last).top, greaterThan(tester.getRect(title).bottom));
    await home.finish();
  });

  testWidgets('says so when there is nothing', (tester) async {
    final home = DownloadsHome(tester);
    await home.start();
    await openPage(home);
    expect(find.textContaining('Nothing is here yet'), findsOneWidget);
    await home.finish();
  });

  testWidgets('has a film go on, wait and go away', (tester) async {
    final home = DownloadsHome(tester)..have(['film1'], missing: {'film1'}, isPaused: true);
    home.titles.isLineCostly = true;
    await home.start();
    await openPage(home);
    HandButton tool() => tester.widget(find.byType(HandButton).hitTestable().last);
    expect(tool().label, 'Go on');

    await tap(home, find.byType(HandButton));
    expect(rows(home), {'The Film1': 'Waits for Wi-Fi'});
    expect(tool().label, 'Remove from this phone');

    await tap(home, find.text('The Film1'));
    await tap(home, find.text('Pause'));
    expect(home.here.wishes.single.isPaused, isTrue);

    await tap(home, find.text('The Film1'));
    await tap(home, find.text('Remove from this phone'));
    await tap(home, find.text('Remove'));
    expect(home.here.wishes, isEmpty);
    await home.finish();
  });

  testWidgets('plays with a tap on the picture, and opens the page with one on the name', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    await home.start();
    await openPage(home);
    await tap(home, find.text('The Film1'));
    expect(find.byType(DetailsScreen), findsOneWidget);

    await home.ctx.back();
    await tap(home, find.byType(PlayPicture));
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(home.ctx.server.to('/Items/film1/PlaybackInfo'), isEmpty);
    await home.ctx.back();
    await home.finish();
  });

  testWidgets('offers the room of what was watched', (tester) async {
    final home = DownloadsHome(tester)..have(['film1', 'film2']);
    await home.start();
    await home.ctx.session.library.setPlayed('film1', isPlayed: true);
    await openPage(home);
    expect(rows(home)['The Film1'], 'Watched · 4 MB · H.264 · 1080p');

    await tap(home, find.textContaining("Remove what you've watched"));
    await tap(home, find.text('Remove'));
    expect(home.here.titles.single.id, 'film2');
    await home.finish();
  });

  testWidgets('takes a whole series away, however its episodes were chosen', (tester) async {
    final home = DownloadsHome(tester)..have(['e1', 'season', 'film1']);
    await home.start();
    await openPage(home);
    final row = find.ancestor(of: find.text('Harbour Lights'), matching: find.byType(PictureRow));
    await home.ctx.fingers.hold(tester.getCenter(row));
    await home.ctx.settle();
    await tap(home, find.text('Remove from this phone'));
    await tap(home, find.text('Remove'));
    expect(home.here.titles.single.id, 'film1');
    await home.finish();
  });

  testWidgets('keys get everywhere', (tester) async {
    final home = DownloadsHome(tester)..have(['film1', 'album']);
    await home.start();
    await openPage(home);
    home.ctx.services.hands!.useKeys();
    await home.ctx.press([down, down, down, select]);
    await home.ctx.settle();
    expect(find.text('Download over mobile data'), findsOneWidget);
    await home.finish();
  });

  group('the settings', () {
    testWidgets('have everything gone, once somebody has said so twice', (tester) async {
      final home = DownloadsHome(tester)..have(['film1', 'album']);
      await home.start();
      await openPage(home);
      await tap(home, find.text('Download settings'));
      expect(find.text('Save to'), findsNothing);

      await tap(home, find.text('Remove all downloads'));
      await tap(home, find.text('Cancel'));
      expect(home.here.wishes, hasLength(2));
      await tap(home, find.text('Remove all downloads'));
      await tap(home, find.text('Remove'));
      expect(home.titles.folder.files, isEmpty);
      await home.finish();
    });

    testWidgets('let someone choose a card', (tester) async {
      final home = DownloadsHome(tester);
      home.titles.places = [
        ...home.titles.places,
        const TitlePlace(id: '1A2B', path: '/card', free: 9, total: 10, isCard: true, name: 'SD card'),
      ];
      await home.start();
      await openPage(home);
      await tap(home, find.text('Download settings'));
      await tap(home, find.text('Save to'));
      await tap(home, find.widgetWithText(OptionRow, 'SD card'));
      expect(home.ctx.services.preferences.downloadPlace.value, '1A2B');
      await home.finish();
    });
  });

  testWidgets('is under Libraries as soon as something is here, with how much that is', (tester) async {
    final home = DownloadsHome(tester)..have(['film1', 'album']);
    await home.start();
    await home.ctx.openPlace('Libraries');
    expect(find.text('3 titles · 12 MB'), findsOneWidget);
    await tap(home, find.text('On this phone'));
    expect(find.byType(HereView), findsOneWidget);

    await home.ctx.back();
    await home.here.removeAll();
    await home.ctx.settle();
    expect(find.text('On this phone'), findsNothing);
    await home.finish();
  });

  testWidgets('opens from what the system shows, wherever someone is', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    home.titles.isAskedFor.value = true;
    await home.start();
    expect(find.byType(HereView), findsOneWidget);

    openItem(tester.element(find.byType(HomeShell)), BaseItemDto(home.items['film0']!));
    await home.ctx.settle();
    expect(find.byType(HereView), findsNothing);
    home.titles.isAskedFor.value = true;
    await home.ctx.settle();
    expect(find.byType(HereView), findsOneWidget);
    expect(home.titles.isAskedFor.value, isFalse);
    await home.finish();
  });

  testWidgets('does not open later when nothing is here any more', (tester) async {
    final home = DownloadsHome(tester);
    home.titles.isAskedFor.value = true;
    await home.start();
    expect(home.titles.isAskedFor.value, isFalse);
    expect(find.byType(HereView), findsNothing);
    await home.finish();
  });

  testWidgets('is in the line of places on a tablet', (tester) async {
    final home = DownloadsHome(tester)..have(['film1']);
    await home.start(phone: const Size(820, 1180));
    await home.ctx.openPlace('On this tablet');
    expect(rows(home), {'The Film1': '4 MB · H.264 · 1080p'});
    await home.finish();
  });

  testWidgets('songs and episodes that are here have a sign', (tester) async {
    final home = DownloadsHome(tester)..have(['album'], missing: {'song2'}, isPaused: true);
    await home.start();
    openItem(tester.element(find.byType(HomeShell)), BaseItemDto(home.items['album']!));
    await home.ctx.settle();
    int signs() => find.descendant(of: find.byType(HereSign), matching: find.byType(Icon)).evaluate().length;
    expect(signs(), 1);

    await home.here.pause(home.here.wishes.single, isPaused: false);
    await home.ctx.settle(const Duration(seconds: 2));
    expect(signs(), 2);
    await home.finish();
  });
}
