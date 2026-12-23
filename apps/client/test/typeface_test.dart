import 'package:client/components/toasts.dart';
import 'package:client/screens/books/book_screen.dart';
import 'package:client/screens/books/text_page.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/live_tv/guide_painter.dart';
import 'package:core/core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'books_test.dart' show newBook, newStory, openBookOf;
import 'harness.dart';
import 'live_tv_server.dart';
import 'music_server.dart';

const _ordinary = 'Figtree';
const _readable = 'Atkinson Hyperlegible Next';

String? _familyOf(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(find.text(text)).text.style?.fontFamily;

PersonPreferences _preferencesOf(TestContext ctx, [String person = 'u1']) =>
    PersonPreferences(ctx.platform.store, 's1/$person');

void main() {
  testWidgets('everything is written in the typeface someone chose, at once and for them only', (tester) async {
    final ctx = TestContext(tester, {});
    await ctx.start();
    await ctx.openSettings('Display');
    expect(_familyOf(tester, 'Dates'), _ordinary);

    await ctx.choose('Typeface');
    await ctx.choose('Easier to read');
    ctx.services.toasts.show(const Toast('A message'));
    await ctx.settle();

    expect(_familyOf(tester, 'Dates'), _readable);
    expect(_familyOf(tester, 'A message'), _readable);
    expect(ctx.isHighlighted('Typeface'), isTrue);
    expect(_preferencesOf(ctx).typeface.value, Typeface.readable);
    expect(_preferencesOf(ctx, 'u2').typeface.value, Typeface.ordinary);
    await ctx.finish();
  });

  testWidgets('subtitles are written in it too', (tester) async {
    final ctx = TestContext(tester, {});
    _preferencesOf(ctx).typeface.value = Typeface.readable;
    await ctx.start();

    await ctx.openSettings('Subtitles');

    expect(_familyOf(tester, 'This is what subtitles\nwill look like'), _readable);
    await ctx.finish();
  });

  testWidgets('the guide takes on another typeface while it is open', (tester) async {
    final ctx = await LiveTvServer(tester).open();
    String? family() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<GuidePainter>()
        .single
        .texts
        .around
        .fontFamily;
    expect(family(), _ordinary);

    ctx.session.preferences.typeface.value = Typeface.readable;
    await ctx.settle();

    expect(family(), _readable);
    await ctx.finish();
  });

  testWidgets('words of a song take it on while they are sung', (tester) async {
    final ctx = TestContext(
      tester,
      MusicServer(
        songs: 1,
        answers: {
          'GET /Items/s1': newSong(1, extra: {'HasLyrics': true}),
          'GET /Audio/s1/Lyrics': {
            'Lyrics': [
              {'Text': 'Out on the water', 'Start': 0},
            ],
          },
        },
      ).all(),
    );
    await ctx.start();
    await ctx.playSongs(1);
    expect(_familyOf(tester, 'Out on the water'), _ordinary);

    ctx.session.preferences.typeface.value = Typeface.readable;
    await ctx.settle();

    expect(_familyOf(tester, 'Out on the water'), _readable);
    await ctx.finish();
  });

  testWidgets('books are laid out in it', (tester) async {
    final book = newBook('b1');
    final ctx = await openBookOf(tester, item: book, file: newStory());
    String? family() => tester.widget<TextPageView>(find.byType(TextPageView)).page.look.around.fontFamily;
    expect(family(), _ordinary);

    await ctx.back();
    ctx.session.preferences.typeface.value = Typeface.readable;
    openBook(tester.element(find.byType(HomeShell)), BaseItemDto(book));
    await ctx.settle();

    expect(family(), _readable);
    await ctx.finish();
  });
}
