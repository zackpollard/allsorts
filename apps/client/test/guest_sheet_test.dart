import 'dart:async';

import 'package:client/components/option_menu.dart';
import 'package:client/screens/guest_sheet.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'guests.dart';
import 'harness.dart';

/// Opens the sheet for a TV that waits for so many. Returns what it asked for, and what will come of it.
extension on GuestContext {
  Future<(DeviceRequest, Future<bool>)> openSheet({int places = 6}) async {
    final request = askFor(places);
    final result = letGuestsIn(home, request, serverId: 's1');
    await settle();
    return (request, result);
  }

  List<String> get listed => [for (final row in _rows) row.option.label];

  List<String> get ticked => [
    for (final row in _rows)
      if (row.isSelected) row.option.label,
  ];

  Iterable<OptionRow> get _rows => tester.widgetList<OptionRow>(
    find.byWidgetPredicate((widget) => widget is OptionRow && widget.option.value is Account),
  );

  Future<void> enterPin(String pin) async {
    for (final digit in pin.split('')) {
      await tap(digit);
    }
  }
}

void main() {
  testWidgets('has whoever is watching ticked, and signs in everybody who is added', (tester) async {
    final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben', 'cat']);
    final (request, result) = await ctx.openSheet();
    expect(ctx.listed, ['Amy', 'Ben', 'Cat']);
    expect(ctx.ticked, ['Amy']);
    expect(find.text('Sign in as Amy'), findsOneWidget);

    await ctx.tap('Ben');
    await ctx.tap('Cat');
    await ctx.tap('Ben');
    expect(ctx.ticked, ['Amy', 'Cat']);
    await ctx.tap('Sign in 2 people');

    expect(await result, isTrue);
    expect(ctx.door.approved, {request.codes[0]: 'amy', request.codes[1]: 'cat'});
    expect(find.text('2 people are signed in on Bedroom TV'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('does nothing while nobody is chosen', (tester) async {
    final ctx = await GuestContext.withGuests(tester);
    await ctx.openSheet();
    await ctx.tap('Amy');
    await ctx.tap('Choose who');

    expect(ctx.door.tried, isEmpty);
    expect(find.text('Choose who'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('signs in nobody when it is left', (tester) async {
    final ctx = await GuestContext.withGuests(tester);
    final (_, result) = await ctx.openSheet();
    await tester.binding.handlePopRoute();
    await ctx.settle();

    expect(await result, isFalse);
    expect(ctx.door.tried, isEmpty);
    await ctx.finish();
  });

  testWidgets('can be used with the keys of a keyboard', (tester) async {
    final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben']);
    final (_, result) = await ctx.openSheet();
    ctx.services.hands!.useKeys();
    await ctx.press([up, down, select, down, select]);

    expect(await result, isTrue);
    expect(ctx.door.approved.values, unorderedEquals(['amy', 'ben']));
    await ctx.finish();
  });

  group('a PIN', () {
    testWidgets('is not asked of whoever is watching, and does not travel', (tester) async {
      final ctx = await GuestContext.withGuests(tester, withPin: {'amy'});
      await ctx.openSheet();

      expect(ctx.ticked, ['Amy']);
      expect(find.text('Asks for their PIN'), findsNothing);
      expect(find.textContaining('PINs stay on this phone'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is asked of anybody else when they are chosen', (tester) async {
      final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben'], withPin: {'ben'});
      await ctx.openSheet();
      expect(find.text('Asks for their PIN'), findsOneWidget);
      expect(find.textContaining('PINs stay'), findsNothing);

      await ctx.tap('Ben');
      await ctx.enterPin('4321');
      await tester.binding.handlePopRoute();
      await ctx.settle();
      expect(ctx.ticked, ['Amy']);

      await ctx.tap('Ben');
      await ctx.enterPin('1234');
      expect(ctx.ticked, ['Amy', 'Ben']);
      expect(find.text('Asks for their PIN'), findsNothing);

      // Once is enough.
      await ctx.tap('Ben');
      await ctx.tap('Ben');
      expect(ctx.ticked, ['Amy', 'Ben']);
      await ctx.finish();
    });
  });

  group('others on the server', () {
    testWidgets('are there for an administrator, and are signed in with their word', (tester) async {
      final ctx = await GuestContext.withGuests(tester, here: ['dan', 'amy']);
      final (request, _) = await ctx.openSheet();
      expect(find.text('Others on this server'), findsOneWidget);
      expect(ctx.listed, ['Dan', 'Amy', 'Ben', 'Cat']);

      await ctx.tap('Cat');
      await ctx.tap('Sign in 2 people');

      expect(ctx.door.approved, {request.codes[0]: 'dan', request.codes[1]: 'cat'});
      await ctx.finish();
    });

    testWidgets('are not there for anybody else', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      await ctx.openSheet();

      expect(find.text('Others on this server'), findsNothing);
      expect(ctx.listed, ['Amy']);
      expect(ctx.server.to('/Users'), isEmpty);
      await ctx.finish();
    });

    testWidgets('come once an administrator with a PIN has entered it', (tester) async {
      final ctx = await GuestContext.withGuests(tester, here: ['amy', 'dan'], withPin: {'dan'});
      await ctx.openSheet();
      expect(ctx.listed, ['Amy', 'Dan']);

      await ctx.tap('Dan');
      await ctx.enterPin('1234');

      expect(ctx.listed, ['Amy', 'Dan', 'Ben', 'Cat']);
      await ctx.finish();
    });
  });

  testWidgets('says how many fit when there are more', (tester) async {
    final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben', 'cat']);
    await ctx.openSheet(places: 2);
    await ctx.tap('Ben');
    await ctx.tap('Cat');

    expect(ctx.ticked, ['Amy', 'Ben']);
    expect(find.text('2 people fit at once'), findsOneWidget);

    await ctx.tap('Amy');
    expect(find.text('2 people fit at once'), findsNothing);
    await ctx.tap('Cat');
    expect(ctx.ticked, ['Ben', 'Cat']);
    await ctx.finish();
  });

  testWidgets('lets another one take the place where there is only one', (tester) async {
    final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben']);
    await ctx.openSheet(places: 1);
    await ctx.tap('Ben');

    expect(ctx.ticked, ['Ben']);
    await ctx.finish();
  });

  testWidgets('says who is not in and why, and keeps them to try again', (tester) async {
    final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben', 'cat']);
    final answer = ctx.server.answers['POST /QuickConnect/Authorize']! as Object? Function(ApiRequest);
    var isBroken = true;
    ctx.server.answers['POST /QuickConnect/Authorize'] = (ApiRequest request) =>
        isBroken && request.uri.queryParameters['userId'] == 'ben'
        ? throw const ServerUnreachable('gone')
        : answer(request);
    final (_, result) = await ctx.openSheet();
    await ctx.tap('Ben');
    await ctx.tap('Sign in 2 people');
    expect(find.text('Not everyone was signed in'), findsOneWidget);
    expect(find.textContaining('Ben: '), findsOneWidget);

    await ctx.tap('OK');
    expect(ctx.ticked, ['Ben']);
    expect(find.text('Signed in there'), findsOneWidget);
    isBroken = false;
    await ctx.tap('Sign in as Ben');

    expect(await result, isTrue);
    expect(ctx.door.approved.values, unorderedEquals(['amy', 'ben']));
    expect(find.text('2 people are signed in on Bedroom TV'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('says who is in when somebody else is given up', (tester) async {
    final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben']);
    final answer = ctx.server.answers['POST /QuickConnect/Authorize']! as Object? Function(ApiRequest);
    ctx.server.answers['POST /QuickConnect/Authorize'] = (ApiRequest request) =>
        request.uri.queryParameters['userId'] == 'ben' ? const ApiResponse(403) : answer(request);
    final (_, result) = await ctx.openSheet();
    await ctx.tap('Ben');
    await ctx.tap('Sign in 2 people');
    await ctx.tap('OK');

    await tester.binding.handlePopRoute();
    await ctx.settle();

    expect(await result, isTrue);
    expect(find.text('Amy is signed in on Bedroom TV'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('has somebody to choose with large texts on a phone on its side', (tester) async {
    final ctx = await GuestContext.withGuests(
      tester,
      here: ['amy', 'ben'],
      withPin: {'amy'},
      phone: const Size(844, 390),
      edges: const EdgeInsets.fromLTRB(59, 0, 59, 21),
      textScale: 2,
    );
    await ctx.openSheet(places: 2);
    await ctx.shoot('guests-low');

    await ctx.tap('Amy');
    expect(ctx.ticked, isEmpty);
    await ctx.tap('Amy');
    await tester.scrollUntilVisible(
      find.textContaining('PINs stay on this phone').hitTestable(),
      40,
      scrollable: find.byType(Scrollable).last,
    );
    await ctx.finish();
  });

  testWidgets('says that the numbers no longer hold, and has nothing more to do then', (tester) async {
    final ctx = await GuestContext.withGuests(tester);
    final (_, result) = await ctx.openSheet();
    ctx.door.forgetCodes();
    await ctx.tap('Sign in as Amy');
    expect(find.text('Nobody was signed in'), findsOneWidget);
    expect(find.textContaining('no longer works for Amy'), findsOneWidget);

    await ctx.tap('OK');

    expect(await result, isFalse);
    expect(find.text('Sign in Bedroom TV'), findsNothing);
    await ctx.finish();
  });

  testWidgets('calls a device that does not say its name another one', (tester) async {
    final ctx = await GuestContext.withGuests(tester);
    unawaited(
      letGuestsIn(
        ctx.home,
        DeviceRequest(server: Uri.parse('http://server'), codes: const ['482913']),
        serverId: 's1',
      ),
    );
    await ctx.settle();

    expect(find.text('Sign in the other device'), findsOneWidget);
    await ctx.finish();
  });
}
