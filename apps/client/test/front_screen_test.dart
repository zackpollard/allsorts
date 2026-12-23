import 'dart:async';

import 'package:client/components/button_row.dart';
import 'package:client/components/question.dart';
import 'package:client/constants.dart';
import 'package:client/input/front_screen.dart';
import 'package:client/input/remote.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'home_view_test.dart' show highlighted, newSections;

void main() {
  testWidgets('a page that finishes loading behind a message leaves the remote there', (tester) async {
    final page = Completer<Object?>();
    final ctx = TestContext(tester, {'GET /Items/m1': page});
    await ctx.start();
    await ctx.press([select]);
    ctx.socket.emit(SessionMessageType.generalCommand, {
      'Name': 'DisplayMessage',
      'Arguments': {'Text': 'Dinner is ready'},
    });
    await ctx.settle();
    expect(ctx.isHighlighted('OK'), isTrue);

    page.complete(newFilm(1));
    await ctx.settle();
    expect(ctx.isHighlighted('OK'), isTrue);
    await ctx.press([select]);

    expect(find.text('Dinner is ready'), findsNothing);
    expect(ctx.platform.player.sessions, isEmpty);
    expect(ctx.isHighlighted('Resume') || ctx.isHighlighted('Play'), isTrue);
    await ctx.finish();
  });

  testWidgets('OK pressed twice in a row opens the page of a film, and does not start it as well', (tester) async {
    final ctx = TestContext(tester, {'GET /Items/m1': newFilm(1)});
    await ctx.start();

    await tester.sendKeyEvent(select);
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(ctx.isHighlighted('Play') || ctx.isHighlighted('Resume'), isTrue);
    await tester.sendKeyEvent(select);
    await ctx.settle();
    expect(ctx.platform.player.sessions, isEmpty);

    await tester.pump(doublePressDelay);
    await ctx.press([select]);
    expect(ctx.platform.player.sessions, isNotEmpty);
    await ctx.finish();
  });

  testWidgets('OK pressed on and on opens the page of a film, and starts it with the third press', (tester) async {
    final ctx = TestContext(tester, {'GET /Items/m1': newFilm(1)});
    await ctx.start();

    for (var press = 0; press < 3; press++) {
      expect(ctx.platform.player.sessions, isEmpty);
      await tester.sendKeyEvent(select);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
    await ctx.settle();

    expect(ctx.platform.player.sessions, isNotEmpty);
    await ctx.finish();
  });

  testWidgets('OK pressed twice in a row counts twice on the same screen', (tester) async {
    var count = 0;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (_, _) => FrontScreen(
          navigator: navigator,
          child: Navigator(
            key: navigator,
            onGenerateRoute: (_) => PageRouteBuilder(
              pageBuilder: (_, _, _) => RemoteArea(
                isAutofocused: true,
                onPress: (_) {
                  count++;
                  return true;
                },
                child: const SizedBox(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(doublePressDelay);

    await tester.sendKeyEvent(select);
    await tester.sendKeyEvent(select);

    expect(count, 2);
  });

  testWidgets('a screen that asks for the remote gets it once it is in front', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    final context = tester.element(find.byType(ButtonRow).first);
    unawaited(askQuestion(context, title: 'Sure?', answers: [('Yes', true)]));
    await ctx.settle();

    final bar = tester.widget<ButtonRow>(find.byType(ButtonRow).first).focusNode!..requestFocus();
    await ctx.settle();
    expect(ctx.isHighlighted('Yes'), isTrue);
    expect(bar.hasFocus, isFalse);
    await ctx.press([select]);

    expect(bar.hasFocus, isTrue);
    await ctx.finish();
  });

  testWidgets('a row that empties behind a page leaves the remote on what takes its place', (tester) async {
    final ctx = TestContext(tester, {
      'GET /DisplayPreferences/usersettings': newSections(const ['smalllibrarytiles', 'resume', 'latestmedia']),
      'POST /UserPlayedItems/m1': {'ItemId': 'm1', 'Key': 'm1', 'Played': true},
      'GET /Items/Latest': [for (var i = 11; i <= 20; i++) newFilm(i)],
    });
    await ctx.start();
    await ctx.press([down, select]);

    ctx.server.answers['GET /UserItems/Resume'] = newPage(const []);
    await ctx.session.library.setPlayed('m1', isPlayed: true);
    await ctx.settle();
    await ctx.back();

    expect(highlighted(tester), 'Film 11');
    expect(tester.getTopLeft(find.text('New in Films')).dy, inInclusiveRange(300, 400));
    await ctx.finish();
  });
}
