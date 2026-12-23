import 'package:client/icons.dart';
import 'package:client/screens/unnoted.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'music_server.dart';

const _switch = "Don't note what I watch";
final _sign = find.descendant(of: find.byType(UnnotedSign), matching: find.byIcon(AppIcons.visibilityOff));

Map<String, Object?> _newMe([Map<String, Object?> policy = const {}]) => {
  'GET /Users/Me': {
    'Id': 'u1',
    'Policy': {'EnableMediaPlayback': true, ...policy},
  },
};

Future<TestContext> _start(WidgetTester tester, [Map<String, Object?> answers = const {}]) async {
  final ctx = TestContext(tester, {..._newMe(), ...answers});
  await ctx.start();
  return ctx;
}

/// The menu of the person is behind the first button in the bar.
Future<void> _openPersonMenu(TestContext ctx) => ctx.press([up, left, left, select]);

void main() {
  testWidgets('is switched on by the person, and seen wherever it matters', (tester) async {
    final ctx = await _start(tester);
    expect(_sign, findsNothing);

    await _openPersonMenu(ctx);
    await ctx.choose(_switch);

    expect(find.textContaining('Your server keeps nothing'), findsOneWidget);
    expect(_sign, findsOneWidget);

    await ctx.press([down, down, select]);
    expect(_sign.hitTestable(), findsOneWidget, reason: 'the page of a film has it too');
    await ctx.press([select, down]);
    expect(find.byKey(const ValueKey('video')), findsOneWidget);
    expect(_sign.hitTestable(), findsOneWidget, reason: 'so do the controls');
    expect(ctx.server.requests.where((request) => request.uri.path.startsWith('/Sessions/Playing')), isEmpty);
    await ctx.finish();
  });

  testWidgets('is switched off again while something plays', (tester) async {
    final ctx = await _start(tester);
    ctx.session.player.isUnnoted.value = true;
    await ctx.play(newFilm(1));
    await ctx.press([down, right, right, right, right, right, select]);

    await ctx.choose(_switch);

    expect(find.text('What you watch is noted again.'), findsOneWidget);
    expect(ctx.server.to('/Sessions/Playing'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('is in the menu of the music, with its sign', (tester) async {
    final ctx = await _start(tester, MusicServer(songs: 1).all());
    await ctx.playSongs(1);
    await ctx.press([right, right, right, right, select]);

    await ctx.choose('$_switch  ·  Off');

    expect(_sign.hitTestable(), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('is not for someone with an age limit, and ends when they get one', (tester) async {
    final ctx = await _start(tester);
    ctx.session.player.isUnnoted.value = true;

    ctx.server.answers.addAll(_newMe({'MaxParentalRating': 9}));
    await ctx.session.profile.reload();
    await _openPersonMenu(ctx);

    expect(ctx.choices, isNot(contains(_switch)));
    expect(ctx.session.player.isUnnoted.value, isFalse);
    expect(_sign, findsNothing);
    await ctx.finish();
  });
}
