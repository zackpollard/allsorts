import 'package:client/screens/home_shell.dart';
import 'package:client/screens/people_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'guests.dart';
import 'harness.dart';

const _sheet = 'Sign in Bedroom TV';

/// What the camera of a phone opens in the app once our page on the web says that it may.
String _link(DeviceRequest request) => '${request.getAddress(overDoorstep: true)}';

void main() {
  testWidgets('a code that the camera of the phone has read opens the app with the question', (tester) async {
    final ctx = await GuestContext.withGuests(tester, linkOf: (door) => _link(newRequest(door, places: 2)));
    expect(find.text(_sheet), findsOneWidget);

    await ctx.tap('Sign in as Amy');

    expect(ctx.door.approved.values, ['amy']);
    expect(find.text('Amy is signed in on Bedroom TV'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('it comes over whatever is open while the app runs, once for each code', (tester) async {
    final ctx = await GuestContext.withGuests(tester);
    await ctx.openSettings('Display');
    expect(find.text(_sheet), findsNothing);

    ctx.platform.links!.open!(_link(newRequest(ctx.door)));
    await ctx.settle();
    expect(find.text(_sheet), findsOneWidget);

    await tester.binding.handlePopRoute();
    await ctx.settle();
    expect(find.text(_sheet), findsNothing);
    await ctx.finish();
  });

  for (final (what, open) in [
    ('that sheet', (GuestContext ctx) async => ctx.platform.links!.open!(_link(newRequest(ctx.door)))),
    (
      'a sheet that waits for a PIN',
      (GuestContext ctx) async {
        ctx.platform.links!.open!(_link(newRequest(ctx.door)));
        await ctx.settle();
        await ctx.tap('Ben');
        expect(find.text('PIN for Ben'), findsOneWidget);
      },
    ),
  ]) {
    testWidgets('another code takes the place of $what', (tester) async {
      final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben'], withPin: {'ben'});
      await open(ctx);
      await ctx.settle();

      final request = newRequest(ctx.door, places: 2);
      ctx.platform.links!.open!(_link(request));
      await ctx.settle();
      expect(find.text(_sheet), findsOneWidget);
      await ctx.tap('Sign in as Amy');

      expect(ctx.door.approved, {request.codes.first: 'amy'});
      expect(find.text(_sheet), findsNothing);
      expect(find.byType(HomeShell).hitTestable(), findsOneWidget);
      await ctx.finish();
    });
  }

  testWidgets('it waits until whoever is asked for their PIN has entered it', (tester) async {
    final ctx = await GuestContext.withGuests(tester, here: ['amy', 'ben'], withPin: {'amy'}, isAskedWho: true);
    expect(find.byType(PeopleScreen), findsOneWidget);
    ctx.platform.links!.open!(_link(newRequest(ctx.door)));
    await ctx.settle();
    expect(find.text(_sheet), findsNothing);

    await ctx.tap('Amy');
    for (final digit in ['1', '2', '3', '4']) {
      await ctx.tap(digit);
    }

    expect(find.text(_sheet), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('it says so when nobody here is on that server', (tester) async {
    final ctx = await GuestContext.withGuests(tester);
    ctx.platform.links!.open!('https://everyfin.org/in#https://films.example.org?code=482913&at=12345678');
    await ctx.settle();

    expect(find.text('Nobody here is on that server'), findsOneWidget);
    expect(find.textContaining('films.example.org'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('it says so as well when nobody is signed in at all', (tester) async {
    final ctx = TestContext(tester, {});
    final links = ctx.platform.links = FakeLinks()
      ..first = 'https://everyfin.org/in#https://films.example.org?code=482913&at=12345678';
    await ctx.start(isSignedIn: false, phone: phoneSize);

    expect(links.open, isNotNull);
    expect(find.text('Nobody here is on that server'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('anything else that is opened is passed over', (tester) async {
    final ctx = await GuestContext.withGuests(tester);
    ctx.platform.links!.open!('https://everyfin.org/in');
    await ctx.settle();

    expect(ctx.services.guestRequest.value, isNull);
    expect(find.textContaining('server'), findsNothing);
    await ctx.finish();
  });
}
