import 'dart:async';

import 'package:client/components/option_menu.dart';
import 'package:client/constants.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  final chosen = <String>[];

  Future<(BuildContext, Future<Option<int>?>)> open(WidgetTester tester, Future<List<Option<int>>> update) async {
    final page = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(1280, 720)),
          child: Navigator(
            onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => SizedBox(key: page)),
          ),
        ),
      ),
    );
    final choice = showOptions(
      page.currentContext!,
      title: 'Playlists',
      options: const [Option(value: 0, label: 'New')],
      update: update,
    );
    await tester.pumpAndSettle();
    return (page.currentContext!, choice);
  }

  testWidgets('adds choices that take a request once they are here', (tester) async {
    final update = Completer<List<Option<int>>>();
    final (_, choice) = await open(tester, update.future);
    expect(find.text('New'), findsOneWidget);

    update.complete(const [Option(value: 0, label: 'New'), Option(value: 1, label: 'Sunday')]);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(down);
    await tester.sendKeyEvent(select);
    await tester.pumpAndSettle();

    expect((await choice)?.value, 1);
  });

  testWidgets('slides in from the side, and fades in for someone who wants less movement', (tester) async {
    for (final (reduceMotion, slides) in [(false, true), (true, false)]) {
      final page = GlobalKey();
      tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(reduceMotion: reduceMotion);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await tester.pumpWidget(
        MediaQuery(
          key: ValueKey(reduceMotion),
          data: const MediaQueryData(size: Size(1280, 720)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Navigator(
              onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => SizedBox(key: page)),
            ),
          ),
        ),
      );
      final panel = showPanel<void>(page.currentContext!, title: 'Playlists', builder: (_) => const SizedBox());
      await tester.pump();
      await tester.pump(routeDuration * 0.5);
      final halfway = tester.getTopLeft(find.text('Playlists')).dx;
      await tester.pumpAndSettle();

      expect(halfway > tester.getTopLeft(find.text('Playlists')).dx, slides);
      Navigator.of(page.currentContext!).pop();
      await panel;
    }
  });

  testWidgets('stays on the choice someone moved to when others come before it', (tester) async {
    final page = GlobalKey();
    Widget newList(List<String> labels) => Directionality(
      textDirection: TextDirection.ltr,
      child: OptionList(
        key: page,
        isAutofocused: true,
        options: [for (final label in labels) Option(value: label, label: label)],
        onSelect: (option) => chosen.add(option.value),
      ),
    );
    await tester.pumpWidget(newList(['a', 'b']));
    await tester.pump();
    await tester.pumpWidget(newList(['new', 'a', 'b']));
    await tester.sendKeyEvent(select);
    expect(chosen, ['new']);

    await tester.sendKeyEvent(down);
    await tester.pumpWidget(newList(['newer', 'new', 'a', 'b']));
    await tester.sendKeyEvent(select);

    expect(chosen, ['new', 'a']);
  });

  testWidgets('stays on the choice in force when others come before it, and in view', (tester) async {
    tester.view
      ..physicalSize = const Size(1280, 720)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = GlobalKey();
    String? kept;
    Widget newList(List<String> labels) => Directionality(
      textDirection: TextDirection.ltr,
      child: OptionList(
        key: page,
        isAutofocused: true,
        selected: 'comedy',
        options: [for (final label in labels) Option(value: label, label: label)],
        onSelect: (option) => kept = option.value,
      ),
    );
    await tester.pumpWidget(newList(['all', 'comedy']));
    await tester.pump();

    await tester.pumpWidget(newList(['all', for (var i = 0; i < 30; i++) 'a$i', 'comedy']));
    await tester.pump();
    expect(find.text('comedy').hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(select);

    expect(kept, 'comedy');
  });

  testWidgets('keeps the choices it has when the request fails', (tester) async {
    final update = Completer<List<Option<int>>>();
    final (_, choice) = await open(tester, update.future);

    update.completeError(Exception());
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(select);
    await tester.pumpAndSettle();

    expect((await choice)?.value, 0);
  });
}
