import 'package:client/components/artwork_image.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/picture_card.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _played = {'Played': true};

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    return loadStrings();
  });

  const episode = BaseItemDto({
    'Type': 'Episode',
    'Name': 'The Lamp',
    'SeriesName': 'Harbour Lights',
    'ParentIndexNumber': 2,
    'IndexNumber': 3,
    'RunTimeTicks': 25200000000,
  });

  test('an episode among others leads with its series', () {
    expect(captionAnywhere(episode), (title: 'Harbour Lights', detail: 'S2 E3 · The Lamp'));
  });

  test('an episode on its series page leads with its own name', () {
    expect(captionInSeries(episode), (title: 'The Lamp', detail: 'S2 E3 · 42m'));
  });

  test('a film shows its year, if known', () {
    expect(captionAnywhere(const BaseItemDto({'Type': 'Movie', 'Name': 'Low Tide', 'ProductionYear': 2019})), (
      title: 'Low Tide',
      detail: '2019',
    ));
    expect(captionAnywhere(const BaseItemDto({'Type': 'Movie', 'Name': 'Low Tide'})).detail, isNull);
  });

  test('a channel shows its number', () {
    expect(captionAnywhere(const BaseItemDto({'Type': 'TvChannel', 'Name': 'Harbour Two', 'ChannelNumber': '2'})), (
      title: 'Harbour Two',
      detail: '2',
    ));
  });

  testWidgets('the logo of a channel is not cut off, as the picture of a film is', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Items': newPage([
        for (final type in ['TvChannel', 'Movie'])
          {
            'Id': type,
            'Type': type,
            'ImageTags': {'Primary': 'a'},
          },
      ]),
    });
    await ctx.start();
    await ctx.press([up, right, select]);

    expect(
      tester
          .widgetList<Image>(find.descendant(of: find.byType(ItemCard), matching: find.byType(Image)))
          .map((image) => image.fit),
      [BoxFit.contain, BoxFit.cover],
    );
    await ctx.finish();
  });

  test('a film of which there are several versions says how many', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await TestContext.loadRealText();

    const film = BaseItemDto({'Type': 'Movie', 'Name': 'Low Tide', 'ProductionYear': 2019, 'MediaSourceCount': 2});

    expect(captionAnywhere(film).detail, '2019 · 2 versions');
  });

  testWidgets('cards are marked with what is left to watch and what is not there', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Items': newPage([
        {
          'Id': 'a',
          'Type': 'Series',
          'UserData': {'UnplayedItemCount': 7},
        },
        {
          'Id': 'b',
          'Type': 'Series',
          'UserData': {'UnplayedItemCount': 250},
        },
        {
          'Id': 'c',
          'Type': 'Series',
          'UserData': {'Played': true},
        },
        {'Id': 'd', 'Type': 'Episode', 'LocationType': 'Virtual', 'PremiereDate': '2001-01-01T00:00:00Z'},
        {'Id': 'e', 'Type': 'Episode', 'LocationType': 'Virtual', 'PremiereDate': '2901-01-01T00:00:00Z'},
        {'Id': 'f', 'Type': 'Program', 'TimerId': 't'},
        {'Id': 'g', 'Type': 'Recording', 'Status': 'InProgress'},
      ]),
    });
    await ctx.start();
    await ctx.press([up, right, select]);

    Finder markOn(int card, Finder mark) => find.descendant(of: find.byType(ItemCard).at(card), matching: mark);
    expect(markOn(0, find.text('7')), findsOneWidget);
    expect(markOn(1, find.text('99+')), findsOneWidget);
    expect(markOn(2, find.byIcon(AppIcons.watched)), findsOneWidget);
    expect(markOn(3, find.text('Missing')), findsOneWidget);
    expect(markOn(4, find.text('Not aired yet')), findsOneWidget);
    expect(markOn(5, find.byIcon(AppIcons.record)), findsOneWidget);
    expect(markOn(6, find.byIcon(AppIcons.record)), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a screen reader says once what it is, whether it was watched, and what is recorded of it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final ctx = TestContext(tester, {
      'GET /Items': newPage([
        {'Id': 'a', 'Name': 'Rain', 'Type': 'Series', 'UserData': _played},
        {'Id': 'b', 'Name': 'Lamps', 'Type': 'Book', 'UserData': _played},
        {'Id': 'c', 'Name': 'Fog', 'Type': 'Series'},
        for (final (id, timer) in [('d', 't'), ('e', null)])
          {
            'Id': id,
            'Name': 'Storm',
            'Type': 'Program',
            'StartDate': '2901-01-01T20:00:00Z',
            'EndDate': '2901-01-01T21:00:00Z',
            'SeriesTimerId': 's',
            'TimerId': timer,
          },
        {'Id': 'f', 'Name': 'Hail', 'Type': 'Recording', 'Status': 'InProgress'},
      ]),
    });
    await ctx.start();
    await ctx.press([up, right, select]);

    String said(int card) => tester.getSemantics(find.byType(PictureCard).at(card)).label;
    expect(
      [for (var card = 0; card < 6; card++) said(card)],
      [
        'Rain\nWatched',
        'Lamps\nFinished',
        'Fog',
        contains('Will be recorded'),
        contains('Not recorded this time'),
        contains('Recording now'),
      ],
    );
    semantics.dispose();
    await ctx.finish();
  });

  testWidgets('an episode that has aired meanwhile no longer says that it has not', (tester) async {
    final airs = testNow(tester).add(const Duration(minutes: 1)).toUtc();
    final ctx = TestContext(tester, {
      'GET /Items': newPage([
        newFilm(1),
        newFilm(2),
        {'Id': 'e', 'Type': 'Episode', 'LocationType': 'Virtual', 'PremiereDate': '$airs'},
      ]),
    });
    await ctx.start();
    await ctx.press([up, right, select, down]);
    expect(find.text('Not aired yet'), findsOneWidget);

    await ctx.settle(const Duration(minutes: 1));
    await ctx.press([right]);

    expect(find.text('Not aired yet'), findsNothing);
    expect(find.text('Missing'), findsOneWidget);
    await ctx.finish();
  });

  test('music shows whose it is', () {
    const song = BaseItemDto({
      'Type': 'Audio',
      'Name': 'Slack Water',
      'Artists': ['Low Tide', 'A Guest'],
    });

    expect(captionAnywhere(song), (title: 'Slack Water', detail: 'Low Tide, A Guest'));
  });

  testWidgets('a name in place of a picture takes as many lines as fit, with every size of texts', (tester) async {
    Future<double> show({required Size size, required double textScale}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Center(
              child: SizedBox.fromSize(
                size: size,
                child: ArtworkImage(
                  artwork: null,
                  width: size.width,
                  name: 'The Extraordinarily Long and Winding Tale of the Clockmaker Who Mislaid October',
                  icon: AppIcons.movie,
                ),
              ),
            ),
          ),
        ),
      );
      if (find.byType(Text).evaluate().isEmpty) {
        return 0;
      }

      // Two lines are twice as high as one.
      final line = tester.widget<Text>(find.byType(Text)).style!;
      return tester.getSize(find.byType(Text)).height / (line.fontSize! * line.height! * textScale);
    }

    await tester.runAsync(TestContext.loadRealText);
    expect(await show(size: Sizes.wide, textScale: 1), moreOrLessEquals(3, epsilon: 0.1));
    expect(await show(size: const Size(200, 112), textScale: 1), moreOrLessEquals(2, epsilon: 0.1));
    expect(await show(size: const Size(200, 112), textScale: 2), moreOrLessEquals(1, epsilon: 0.1));
    expect(await show(size: const Size(154, 87), textScale: 2), 0, reason: 'half a line is none');
    expect(find.byIcon(AppIcons.movie), findsOneWidget);
  });
}
