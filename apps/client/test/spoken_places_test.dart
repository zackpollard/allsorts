import 'dart:ui';

import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:core/core.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'books_test.dart' show newBook, newStory, openBookOf;
import 'episodes.dart';
import 'films_server.dart';
import 'harness.dart';
import 'live_tv_server.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _phoneLying = Size(844, 390);
const _tablet = Size(820, 1180);
const _tabletLying = Size(1180, 820);

/// The most that may lie on something with a name, as "Play" and "More" do on a title.
const _guests = 2;

Rect _placeOf(SemanticsNode node) {
  var place = node.rect;
  for (SemanticsNode? around = node; around != null; around = around.parent) {
    if (around.transform case final Matrix4 way) {
      place = MatrixUtils.transformRect(way, place);
    }
  }
  return place;
}

List<String> _inside(Rect place, List<(String, Rect)> named) => [
  for (final (name, other) in named)
    if (other != place && place.inflate(0.5).expandToInclude(other) == place.inflate(0.5)) name,
];

/// Everything beside a sheet closes it, and lies behind it as well.
const _besideSheet = 'Close';

/// Whoever has the screen read to them touches it to hear what is there. A name whose place is the whole page is all they hear.
void expectOwnPlaces(WidgetTester tester) {
  final nodes = find.semantics.byPredicate((node) => node.label.isNotEmpty && !node.isInvisible).evaluate().toList();
  final named = [for (final node in nodes) (node.label, _placeOf(node))];
  expect(named.length, greaterThan(_guests));
  expect([
    for (final (name, place) in named)
      if (name != _besideSheet)
        if (_inside(place, named) case final guests when guests.length > _guests) '$name: ${guests.take(4)}',
  ], isEmpty);
  // The name and what a press does have to be in the same place, or nothing can be pressed there.
  expect([
    for (final data in nodes.map((node) => node.getSemanticsData()))
      if (data.flagsCollection.isButton && data.flagsCollection.isEnabled != Tristate.isFalse)
        if (!data.hasAction(SemanticsAction.tap)) data.label,
  ], isEmpty);
}

void main() {
  /// Reads the page that is open, at its top and further down.
  Future<void> read(TestContext ctx) async {
    ctx.services.hands!.useFinger();
    await ctx.settle();
    expectOwnPlaces(ctx.tester);
    await ctx.fingers.pull(const Offset(350, 380), const Offset(350, 80));
    await ctx.settle();
    expectOwnPlaces(ctx.tester);
  }

  for (final (form, size) in [
    ('a phone', _phone),
    ('a phone that lies', _phoneLying),
    ('a tablet', _tablet),
    ('a tablet that lies', _tabletLying),
  ]) {
    group('on $form each name has a place of its own', () {
      testWidgets('in a library and on the page of a film', (tester) async {
        final semantics = tester.ensureSemantics();
        final ctx = TestContext(tester, {
          'GET /Items': FilmsServer(40).answer,
          'GET /UserViews': newPage([
            {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
          ]),
          'GET /Items/${newFilm(1)['Id']}': newFilm(1),
        });
        await ctx.start(phone: size);
        await ctx.openPlace('Films');
        await read(ctx);

        openItem(tester.element(find.byType(HomeShell, skipOffstage: false)), BaseItemDto(newFilm(1)));
        await ctx.settle();
        await read(ctx);
        semantics.dispose();
        await ctx.finish();
      });

      testWidgets('in the list of channels', (tester) async {
        final semantics = tester.ensureSemantics();
        final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels, phone: size);

        ctx.services.hands!.useFinger();
        await ctx.settle();
        expectOwnPlaces(tester);
        semantics.dispose();
        await ctx.finish();
      });

      testWidgets('in a video', (tester) async {
        final semantics = tester.ensureSemantics();
        final ctx = TestContext(tester, newSeriesAnswers());
        await ctx.start(phone: size);
        await ctx.play(newEpisode(1));

        expectOwnPlaces(tester);
        semantics.dispose();
        await ctx.finish();
      });

      testWidgets('over a book', (tester) async {
        final semantics = tester.ensureSemantics();
        final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory(), phone: size);
        await ctx.press([down]);

        // The story itself is all over the page.
        final name = find.semantics.byLabel(newBook('b1')['Name']! as String).evaluate().single;
        expect(_placeOf(name).height, lessThan(fingerRoom));
        semantics.dispose();
        await ctx.finish();
      });

      testWidgets('with a song', (tester) async {
        final semantics = tester.ensureSemantics();
        final ctx = TestContext(tester, MusicServer().all());
        await ctx.start(phone: size);
        await ctx.playSongs(2);
        expectOwnPlaces(tester);
        await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.queue)));
        await ctx.settle();

        expectOwnPlaces(tester);
        semantics.dispose();
        await ctx.finish();
      });
    });
  }
}
