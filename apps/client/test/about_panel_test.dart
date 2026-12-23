import 'package:client/screens/details/person_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

final _story = 'A lighthouse keeper finds a boat without anyone in it. ' * 40;

Map<String, Object?> _newPerson(int number, {String type = 'Actor'}) => {
  'Id': 'p$number',
  'Name': 'Person $number',
  'Role': 'Role $number',
  'Type': type,
};

Map<String, Object?> _newFilmAbout({String? overview, List<Map<String, Object?>> people = const []}) => newFilm(
  1,
  extra: {
    'Overview': overview,
    'People': people,
    'MediaType': 'Video',
    'MediaSources': [
      {'Id': 'm1', 'Container': 'mkv', 'SupportsDirectPlay': true, 'MediaStreams': <Object>[]},
    ],
  },
);

void main() {
  Future<TestContext> play(WidgetTester tester, Map<String, Object?> film) async {
    final ctx = TestContext(tester, {
      'GET /Items/m1': film,
      'POST /Items/m1/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': film['MediaSources']},
      for (final number in [1, 2, 3])
        'GET /Items/p$number': {'Id': 'p$number', 'Name': 'Person $number', 'Type': 'Person'},
    });
    await ctx.start();
    await ctx.play(film);
    await ctx.press([down, right, right, select]);
    return ctx;
  }

  final people = [_newPerson(1), _newPerson(2), _newPerson(3, type: 'GuestStar')];
  bool isMoving(TestContext ctx) => ctx.session.player.playback.state.value.phase == PlaybackPhase.playing;

  testWidgets('tells what a film is about and who is in it, while it goes on', (tester) async {
    final ctx = await play(tester, _newFilmAbout(overview: 'A boat drifts ashore.', people: people));

    await ctx.choose('About this title');
    await ctx.shoot('about_title');

    expect(find.text('A boat drifts ashore.'), findsOneWidget);
    expect(find.text('Role 1'), findsOneWidget);
    expect(isMoving(ctx), isTrue);
    await ctx.finish();
  });

  testWidgets('leads to a person and back, and the film waits meanwhile', (tester) async {
    final ctx = await play(tester, _newFilmAbout(overview: 'A boat drifts ashore.', people: people));
    await ctx.choose('About this title');

    await ctx.press([down, down, down]);
    expect(ctx.isHighlighted('Person 3'), isTrue);
    await ctx.press([select]);
    expect(find.byType(PersonScreen), findsOneWidget);
    expect(isMoving(ctx), isFalse);

    await ctx.back();
    expect(ctx.isHighlighted('Person 3'), isTrue);
    expect(isMoving(ctx), isTrue);
    await ctx.back();
    expect(find.text('Role 1'), findsNothing);
    expect(find.byType(PlayerScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('keeps the highlighted person in view at another zoom level', (tester) async {
    final many = [for (var i = 1; i <= 30; i++) _newPerson(i)];
    final ctx = await play(tester, _newFilmAbout(overview: _story, people: many));
    ctx.session.preferences.zoom.value = 80;
    await ctx.choose('About this title');
    while (!ctx.isHighlighted('Person 15')) {
      await ctx.press([down]);
    }

    for (final zoom in [125, 80]) {
      ctx.session.preferences.zoom.value = zoom;
      await ctx.settle();

      expect(ctx.isHighlighted('Person 15'), isTrue);
      expect(tester.getCenter(find.text('Person 15')).dy, inInclusiveRange(300, 500));
    }
    await ctx.finish();
  });

  testWidgets('a film that was paused stays so', (tester) async {
    final ctx = await play(tester, _newFilmAbout(people: people));
    await ctx.press([LogicalKeyboardKey.mediaPause]);
    await ctx.choose('About this title');

    await ctx.press([down, select]);
    await ctx.back();

    expect(isMoving(ctx), isFalse);
    await ctx.finish();
  });

  testWidgets('a long text can be read to its end before the people come', (tester) async {
    final ctx = await play(tester, _newFilmAbout(overview: _story, people: people));
    await ctx.choose('About this title');
    final view = tester.getRect(find.byType(CustomScrollView));
    double textEnd() => tester.getRect(find.text(_story)).bottom;
    expect(textEnd(), greaterThan(view.bottom));

    while (!ctx.isHighlighted('Person 1')) {
      final wasInView = textEnd() <= view.bottom + 21;
      await ctx.press([down]);
      expect(ctx.isHighlighted('Person 1'), wasInView);
    }
    await ctx.press([up]);
    expect(ctx.isHighlighted('Person 1'), isFalse);
    expect(textEnd(), closeTo(view.bottom, 21));
    await ctx.finish();
  });

  testWidgets('is left out where there is nothing to tell', (tester) async {
    final ctx = await play(tester, _newFilmAbout());

    expect(ctx.choices, isNot(contains('About this title')));
    await ctx.finish();
  });
}
