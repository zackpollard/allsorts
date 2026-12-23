import 'dart:async';

import 'package:client/components/button_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/screens/details/season_episodes.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/scope.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _played = {'Played': true, 'Key': 'k'};
const _favorite = {'IsFavorite': true, 'Key': 'k'};

/// Opens the page of [item] and then holds everything the server is asked about it, so that only its answer to the mark
/// can change what is on screen.
Future<(TestContext, Completer<Object?>)> _open(
  WidgetTester tester,
  Map<String, Object?> item, [
  Map<String, Object?> answers = const {},
]) async {
  final path = 'GET /Items/${item['Id']}';
  final ctx = TestContext(tester, {path: item, ...answers});
  await ctx.start();
  openItem(tester.element(find.byType(HomeShell)), BaseItemDto(item));
  await ctx.settle();
  final again = Completer<Object?>();
  ctx.server.answers[path] = again;
  return (ctx, again);
}

RowAction _button(WidgetTester tester, String label) => tester
    .widgetList<ButtonRow>(find.byType(ButtonRow))
    .expand((row) => row.actions)
    .singleWhere((action) => action.label == label);

/// Goes to the button and presses it.
Future<void> _press(WidgetTester tester, TestContext ctx, String label) async {
  for (var i = 0; i < 10 && !ctx.isHighlighted(label); i++) {
    await ctx.press([right]);
  }
  await ctx.press([select]);
}

void main() {
  group('the button says so as soon as the server has taken it', () {
    final film = {...newFilm(1), 'Id': 'x'};
    const contents = {
      'GET /Items': {
        'Items': [
          {'Id': 'm2', 'Name': 'Film 2', 'Type': 'Movie'},
        ],
        'TotalRecordCount': 1,
      },
    };
    const series = {'Id': 'x', 'Name': 'Harbour', 'Type': 'Series'};
    const person = {'Id': 'x', 'Name': 'Ada Moor', 'Type': 'Person'};
    const collection = {'Id': 'x', 'Name': 'Harbour', 'Type': 'BoxSet'};
    final cases = <(String, String label, Map<String, Object?> item, Map<String, Object?> answers)>[
      ('a film that was watched', 'Watched', film, {}),
      ('a film that is a favourite', 'Favourite', film, {}),
      ('a series that was watched', 'Watched', series, {}),
      ('a series that is a favourite', 'Favourite', series, {}),
      ('someone who is a favourite', 'Favourite', person, {}),
      ('a collection that was watched', 'Watched', collection, contents),
      ('a collection that is a favourite', 'Favourite', collection, contents),
    ];
    for (final (name, label, item, answers) in cases) {
      testWidgets(name, (tester) async {
        final (path, data) = label == 'Watched' ? ('UserPlayedItems', _played) : ('UserFavoriteItems', _favorite);
        final mark = Completer<Object?>();
        final (ctx, again) = await _open(tester, item, {'POST /$path/x': mark, ...answers});
        await _press(tester, ctx, label);
        expect(_button(tester, label).isOn, isFalse);

        mark.complete(data);
        await ctx.settle();

        expect(_button(tester, label).isOn, isTrue);
        expect(ctx.isHighlighted(label), isTrue);
        again.complete({...item, 'UserData': data});
        await ctx.settle();
        expect(_button(tester, label).isOn, isTrue);
        expect(ctx.isHighlighted(label), isTrue);
        await ctx.finish();
      });
    }

    testWidgets('a season that was watched', (tester) async {
      const season = {'Id': 'x', 'Name': 'Season 1', 'Type': 'Season', 'SeriesId': 'series'};
      final (ctx, _) = await _open(tester, season, {
        'GET /Shows/series/Episodes': newPage(const []),
        'POST /UserPlayedItems/x': _played,
      });

      await ctx.press([select]);

      expect(find.text('Mark as unwatched'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('an episode marked from the row it is in', (tester) async {
      const series = {'Id': 'series', 'Name': 'Harbour', 'Type': 'Series'};
      final episode = {...newFilm(1), 'Id': 'e1', 'Type': 'Episode', 'SeriesId': 'series', 'SeasonId': 'season1'};
      final (ctx, _) = await _open(tester, series, {
        'GET /Shows/NextUp': newPage([episode]),
        'GET /Shows/series/Episodes': newPage([episode]),
        'GET /Items/e1': episode,
        'POST /UserPlayedItems/e1': _played,
      });
      ctx.server.answers['GET /Shows/series/Episodes'] = Completer<Object?>();
      bool isMarked() {
        final card = find.descendant(of: find.byType(SeasonEpisodes), matching: find.byType(ItemCard));
        return tester.widget<ItemCard>(card).item.isPlayed;
      }

      await ctx.press([down]);
      await ctx.hold(select);
      expect(isMarked(), isFalse);

      await ctx.choose('Mark as watched');

      expect(isMarked(), isTrue);
      await ctx.finish();
    });
  });

  testWidgets('what belongs to the title is asked for once more, not twice', (tester) async {
    final (ctx, again) = await _open(tester, newFilm(1), {'POST /UserPlayedItems/m1': _played});
    expect(ctx.server.to('/Items/m1/Similar'), hasLength(1));

    await _press(tester, ctx, 'Watched');
    expect(ctx.server.to('/Items/m1/Similar'), hasLength(1));
    again.complete({...newFilm(1), 'UserData': _played});
    await ctx.settle();

    expect(ctx.server.to('/Items/m1/Similar'), hasLength(2));
    await ctx.finish();
  });

  testWidgets('a refusal leaves the button as it was, and says so', (tester) async {
    final (ctx, _) = await _open(tester, newFilm(1), {'POST /UserPlayedItems/m1': 403});

    await _press(tester, ctx, 'Watched');

    expect(_button(tester, 'Watched').isOn, isFalse);
    expect(find.text("Your account isn't allowed to do that"), findsOneWidget);
    expect(ctx.server.to('/Items/m1/Similar'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('an answer from before the mark does not take it back', (tester) async {
    final mark = Completer<Object?>();
    final (ctx, before) = await _open(tester, newFilm(1), {'POST /UserPlayedItems/m1': mark});
    SessionScope.of(tester.element(find.byType(DetailsScreen))).library.markChanged();
    await _press(tester, ctx, 'Watched');
    final after = Completer<Object?>();
    ctx.server.answers['GET /Items/m1'] = after;
    mark.complete(_played);
    await ctx.settle();

    before.complete(newFilm(1));
    await ctx.settle();

    expect(_button(tester, 'Watched').isOn, isTrue);
    after.complete({...newFilm(1), 'UserData': _played});
    await ctx.settle();
    expect(_button(tester, 'Watched').isOn, isTrue);
    await ctx.finish();
  });

  testWidgets('a mark stays when the page cannot be loaded again', (tester) async {
    final (ctx, _) = await _open(tester, newFilm(1), {'POST /UserPlayedItems/m1': _played});
    ctx.server.answers['GET /Items/m1'] = 500;

    await _press(tester, ctx, 'Watched');

    expect(_button(tester, 'Watched').isOn, isTrue);
    await ctx.finish();
  });

  testWidgets('a second mark keeps the first', (tester) async {
    final (ctx, _) = await _open(tester, newFilm(1), {
      'POST /UserPlayedItems/m1': _played,
      'POST /UserFavoriteItems/m1': {..._played, ..._favorite},
    });

    await _press(tester, ctx, 'Watched');
    await _press(tester, ctx, 'Favourite');

    expect(_button(tester, 'Watched').isOn, isTrue);
    expect(_button(tester, 'Favourite').isOn, isTrue);
    await ctx.finish();
  });

  testWidgets('another version does not bring an old mark back', (tester) async {
    Map<String, Object?> version(String id, String name) => {
      ...((newFilm(1)['MediaSources']! as List<Object?>).single! as Map<String, Object?>),
      'Id': id,
      'Name': name,
    };
    final film = {
      ...newFilm(1),
      'MediaSources': [version('m1', 'Short'), version('m2', 'Long')],
    };
    final (ctx, again) = await _open(tester, film, {
      'POST /UserPlayedItems/m1': _played,
      'GET /Items/m2': {...film, 'Id': 'm2'},
    });
    await _press(tester, ctx, 'Watched');
    // On another device, somebody has taken it back since.
    again.complete(film);
    await ctx.settle();
    expect(_button(tester, 'Watched').isOn, isFalse);
    ctx.server.answers['GET /Items/m1'] = Completer<Object?>();

    await ctx.press([down, select]);
    await ctx.choose('Long');

    expect(_button(tester, 'Watched').isOn, isFalse);
    await ctx.finish();
  });
}
