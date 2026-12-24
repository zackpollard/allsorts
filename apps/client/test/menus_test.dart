import 'package:client/components/desk_text.dart';
import 'package:client/components/reading_page.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/search_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'test_clipboard.dart';
import 'test_mouse.dart';

const _zooms = {MenuChoice.zoomReset, MenuChoice.zoomIn, MenuChoice.zoomOut};
const _places = {MenuChoice.settings, MenuChoice.search};
const _always = {MenuChoice.undo, MenuChoice.redo, MenuChoice.paste};

void main() {
  Future<(TestContext, FakeMenus)> start(WidgetTester tester, {bool isSignedIn = true}) async {
    final ctx = TestContext(tester, const {});
    final menus = ctx.platform.menus = FakeMenus();
    await ctx.start(isSignedIn: isSignedIn, window: const Size(1280, 800));
    return (ctx, menus);
  }

  testWidgets('offer places to whoever is signed in, except over a video', (tester) async {
    final (ctx, menus) = await start(tester);
    expect(menus.offered, {..._zooms, ..._places});

    await ctx.play(newFilm(1));
    expect(menus.offered, _zooms);
    await ctx.session.player.stop();
    await ctx.settle();

    expect(menus.offered, {..._zooms, ..._places});
    await ctx.finish();
  });

  testWidgets('offer no places to nobody', (tester) async {
    final (ctx, menus) = await start(tester, isSignedIn: false);
    expect(menus.offered, _zooms);

    await ctx.finish();
  });

  testWidgets('lead to the search from any page', (tester) async {
    final (ctx, menus) = await start(tester);
    await ctx.press([down, select]);

    menus.sink.add(MenuChoice.search);
    await ctx.settle();

    expect(find.byType(SearchView), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('offer to paste into the search right after another page', (tester) async {
    final (ctx, menus) = await start(tester);
    for (final place in [MenuChoice.settings, MenuChoice.search]) {
      menus.sink.add(place);
      await ctx.settle();
    }

    expect(menus.offered, {..._zooms, ..._places, ..._always});
    await ctx.finish();
  });

  testWidgets('change how large everything is', (tester) async {
    final (ctx, menus) = await start(tester);
    int zoom() => ctx.services.preferences.zoom.value;

    menus.sink.add(MenuChoice.zoomIn);
    expect(zoom(), 110);
    menus.sink
      ..add(MenuChoice.zoomReset)
      ..add(MenuChoice.zoomOut);

    expect(zoom(), 90);
    await ctx.finish();
  });

  group('over a text field', () {
    testWidgets('offer only what does something there', (tester) async {
      putOnClipboard(tester);
      final (ctx, menus) = await start(tester, isSignedIn: false);

      await ctx.press([enterKey]);
      expect(menus.offered, {..._zooms, ..._always});
      await ctx.type('house');
      expect(menus.offered, {..._zooms, ..._always, MenuChoice.selectAll});
      menus.sink.add(MenuChoice.selectAll);
      await ctx.settle();

      expect(menus.offered, {..._zooms, ..._always, MenuChoice.selectAll, MenuChoice.cut, MenuChoice.copy});
      await ctx.finish();
    });

    testWidgets('edit the text', (tester) async {
      final readClipboard = putOnClipboard(tester);
      final (ctx, menus) = await start(tester, isSignedIn: false);
      Future<String> choose(MenuChoice choice) async {
        menus.sink.add(choice);
        await ctx.settle();
        return DeskText.inUse!.textEditingValue.text;
      }

      await ctx.press([enterKey]);
      await ctx.type('house');
      await choose(MenuChoice.selectAll);
      expect(await choose(MenuChoice.copy), 'house');
      expect(readClipboard(), 'house');
      expect(await choose(MenuChoice.cut), isEmpty);
      expect(await choose(MenuChoice.paste), 'house');
      expect(await choose(MenuChoice.undo), isEmpty);
      expect(await choose(MenuChoice.redo), 'house');

      await ctx.finish();
    });

    testWidgets('do nothing that is not offered any more', (tester) async {
      final (ctx, menus) = await start(tester);

      menus.sink.add(MenuChoice.paste);
      await ctx.settle();

      expect(tester.takeException(), isNull);
      await ctx.finish();
    });
  });

  testWidgets('copy what is marked on a page', (tester) async {
    final readClipboard = putOnClipboard(tester);
    final (ctx, menus) = await start(tester);
    openReadingPage(tester.element(find.byType(HomeShell)), title: 'Story', children: const [Text('Once upon a time')]);
    await ctx.settle();

    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.text('Story'));
    await mouse.press(times: 2);
    expect(menus.offered, {..._zooms, ..._places, MenuChoice.copy});
    menus.sink.add(MenuChoice.copy);
    await ctx.settle();
    expect(readClipboard(), 'Story');

    await ctx.back();
    expect(menus.offered, {..._zooms, ..._places});
    await ctx.finish();
  });
}
