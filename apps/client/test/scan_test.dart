import 'dart:async';

import 'package:client/app.dart';
import 'package:client/components/code_camera.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/settings/approve_device_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'guests.dart';
import 'harness.dart';

const _offer = 'Read the code with the camera';

extension on GuestContext {
  Future<void> openPage() async {
    unawaited(Navigator.of(home).push(screenRoute<void>(const ApproveDeviceScreen())));
    await settle();
  }

  bool get isOpen => find.byType(ApproveDeviceScreen).evaluate().isNotEmpty;

  /// The sheet about who is to be signed in.
  bool get isAsking => find.text('Sign in Bedroom TV').evaluate().isNotEmpty;

  Future<void> goBack() async {
    await tester.binding.handlePopRoute();
    await settle();
  }
}

void main() {
  group('the camera', () {
    testWidgets('is asked for with its button and not before', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      ctx.camera.mayLook = false;
      await ctx.openPage();
      expect(ctx.camera.questions, 0);
      expect(ctx.camera.isOn, isFalse);

      await ctx.tap(_offer);

      expect(ctx.camera.questions, 1);
      expect(ctx.camera.isOn, isTrue);
      expect(find.byType(Texture), findsOneWidget);
      expect(find.text(_offer), findsNothing);
      await ctx.finish();
    });

    testWidgets('stays off after a no, and can be asked for again', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      ctx.camera
        ..mayLook = false
        ..answer = CameraAnswer.no;
      await ctx.openPage();
      await ctx.tap(_offer);

      expect(ctx.camera.isOn, isFalse);
      expect(find.text(_offer), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says where it can be allowed when the phone no longer asks, and is on once it is', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      ctx.camera
        ..mayLook = false
        ..answer = CameraAnswer.never;
      await ctx.openPage();
      await ctx.tap(_offer);
      expect(find.textContaining('in the settings of this phone'), findsOneWidget);

      await ctx.tap('Open the settings');
      expect(ctx.camera.visits, 1);
      hideApp(tester);
      ctx.camera.mayLook = true;
      showApp(tester);
      await ctx.settle();

      expect(ctx.camera.isOn, isTrue);
      expect(find.textContaining('in the settings of this phone'), findsNothing);
      await ctx.finish();
    });

    testWidgets('stays off when the app is out of sight by the time of the answer', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      final answer = Completer<CameraAnswer>();
      ctx.camera
        ..mayLook = false
        ..later = answer.future;
      await ctx.openPage();
      await ctx.tap(_offer);
      hideApp(tester);
      answer.complete(CameraAnswer.yes);
      await ctx.settle();
      expect(ctx.camera.isOn, isFalse);

      showApp(tester);
      await ctx.settle();
      expect(ctx.camera.isOn, isTrue);
      await ctx.finish();
    });

    testWidgets('leaves the six digits as they were', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      ctx.camera
        ..mayLook = false
        ..answer = CameraAnswer.never;
      final code = ctx.askFor(1).codes.single;
      await ctx.openPage();
      await ctx.tap(_offer);
      for (final digit in code.split('')) {
        await ctx.tap(digit);
      }

      expect(ctx.door.approved, {code: 'amy'});
      await ctx.finish();
    });

    testWidgets('has no place on a device without one', (tester) async {
      final ctx = await GuestContext.withGuests(tester, hasCamera: false);
      await ctx.openPage();

      expect(find.byType(CodeCamera), findsNothing);
      expect(find.textContaining('camera'), findsNothing);
      await ctx.finish();
    });

    testWidgets('is off while something else is in front, and when the app is out of sight', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      await ctx.openPage();
      await ctx.show(ctx.askFor(1));
      expect(ctx.isAsking, isTrue);
      expect(ctx.camera.isOn, isFalse);

      await ctx.goBack();
      expect(ctx.camera.isOn, isTrue);
      hideApp(tester);
      await ctx.settle();
      expect(ctx.camera.isOn, isFalse);
      showApp(tester);
      await ctx.settle();
      expect(ctx.camera.isOn, isTrue);
      await ctx.goBack();
      expect(ctx.isOpen, isFalse);
      expect(ctx.camera.isOn, isFalse);
      await ctx.finish();
    });

    testWidgets('waits until the page stands still', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      unawaited(Navigator.of(ctx.home).push(screenRoute<void>(const ApproveDeviceScreen())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(CodeCamera), findsOneWidget);
      expect(ctx.camera.isOn, isFalse);

      await ctx.settle();
      expect(ctx.camera.isOn, isTrue);
      await ctx.finish();
    });

    testWidgets('stays off when the page goes back before it stands still', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      unawaited(Navigator.of(ctx.home).push(screenRoute<void>(const ApproveDeviceScreen())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      Navigator.of(ctx.home).pop();
      await ctx.settle();

      expect(ctx.camera.isOn, isFalse);
      await ctx.finish();
    });

    testWidgets('goes off when the page is left while it starts', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      final held = ctx.camera.held = Completer();
      await ctx.openPage();
      await ctx.goBack();
      held.complete();
      await ctx.settle();

      expect(ctx.camera.isOn, isFalse);
      expect(ctx.logger.errors, isEmpty);
      await ctx.finish();
    });

    testWidgets('says that it does not start, and tries again', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      ctx.camera.isBroken = true;
      await ctx.openPage();
      expect(find.textContaining("The camera doesn't start"), findsOneWidget);

      ctx.camera.isBroken = false;
      await ctx.tap('Try again');

      expect(ctx.camera.isOn, isTrue);
      await ctx.finish();
    });

    testWidgets('says so as well when another app takes it', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      await ctx.openPage();
      ctx.camera.end();
      await ctx.settle();

      expect(find.textContaining("The camera doesn't start"), findsOneWidget);
      expect(find.byType(Texture), findsNothing);
      await ctx.finish();
    });

    testWidgets('has its picture upright, however the phone is held', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      await ctx.openPage();

      for (final quarters in [1, 0, 3, 2]) {
        ctx.camera.quarters.value = quarters;
        await ctx.settle();

        expect(tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns, quarters);
      }
      await ctx.finish();
    });

    testWidgets('goes on when the phone is turned', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      await ctx.openPage();
      final before = tester.state(find.byType(CodeCamera));
      tester.view.physicalSize = const Size(844, 390);
      await ctx.settle();

      expect(tester.state(find.byType(CodeCamera)), before);
      expect(ctx.camera.isOn, isTrue);
      await ctx.finish();
    });
  });

  for (final (name, size, edges, textScale) in [
    ('upright', phoneSize, const EdgeInsets.only(top: 47, bottom: 34), 1.0),
    ('on a small phone', const Size(360, 640), const EdgeInsets.symmetric(vertical: 24), 1.0),
    ('lying', const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21), 1.0),
    ('with large texts', phoneSize, const EdgeInsets.only(top: 47, bottom: 34), 2.0),
    ('on a tablet', const Size(820, 1180), const EdgeInsets.symmetric(vertical: 24), 1.0),
  ]) {
    testWidgets('has room for a finger everywhere, $name', (tester) async {
      final ctx = await GuestContext.withGuests(
        tester,
        here: ['dan', 'amy', 'ben'],
        phone: size,
        edges: edges,
        textScale: textScale,
      );
      ctx.camera.mayLook = false;
      await ctx.openPage();
      expectTargets(tester);
      expect(tester.getSize(find.byType(CodeCamera)).height, greaterThanOrEqualTo(120));

      await ctx.tap(_offer);
      expectTargets(tester);
      await ctx.show(ctx.askFor(6));
      expect(ctx.isAsking, isTrue);
      expectTargets(tester);
      await ctx.finish();
    });
  }

  group('a code', () {
    testWidgets('of a TV signs in who is watching, and the page has done its work', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      final request = ctx.askFor(6);
      await ctx.openPage();
      await ctx.show(request);
      expect(ctx.door.tried, isEmpty);

      await ctx.tap('Sign in as Amy');

      expect(ctx.door.approved, {request.codes.first: 'amy'});
      expect(ctx.isOpen, isFalse);
      expect(find.text('Amy is signed in on Bedroom TV'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is for whoever an administrator has chosen on the page', (tester) async {
      final ctx = await GuestContext.withGuests(tester, here: ['dan', 'amy']);
      final request = ctx.askFor(6);
      await ctx.openPage();
      await ctx.tap('For Dan');
      await ctx.tap('Ben');
      await ctx.show(request);

      await ctx.tap('Sign in as Ben');

      expect(ctx.door.approved, {request.codes.first: 'ben'});
      await ctx.finish();
    });

    testWidgets('is for nobody yet where the one who was chosen has a PIN here', (tester) async {
      final ctx = await GuestContext.withGuests(tester, here: ['dan', 'amy'], withPin: {'amy'});
      await ctx.openPage();
      await ctx.tap('For Dan');
      await ctx.tap('Amy');
      await ctx.show(ctx.askFor(6));

      expect(ctx.isAsking, isTrue);
      expect(find.text('Choose who'), findsOneWidget);
      await ctx.finish();
    });

    for (final (what, text) in [
      ('of something else', 'https://example.org/menu'),
      ('that is cut off', 'http://server/web/#/quickconnect?code=1234'),
      ('with words', 'WIFI:S:Home;T:WPA;P:secret;;'),
    ]) {
      testWidgets('$what is passed over without a word', (tester) async {
        final ctx = await GuestContext.withGuests(tester);
        await ctx.openPage();
        final asked = ctx.server.requests.length;
        ctx.camera.show(text);
        await ctx.settle();

        expect(ctx.isAsking, isFalse);
        expect(find.textContaining('another server'), findsNothing);
        expect(ctx.server.requests, hasLength(asked));
        await ctx.finish();
      });
    }

    testWidgets('of another server says which, and nobody asks that one anything', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      ctx.platform.otherApps = FakeApps();
      await ctx.openPage();
      await ctx.tap('4');
      final typed = find.text('4').evaluate().length;
      final asked = ctx.server.requests.length;
      ctx.camera.show('https://films.example.org/web/#/quickconnect?code=482913&at=12345678');
      await ctx.settle();

      expect(find.textContaining('for another server, films.example.org'), findsOneWidget);
      expect(typed, greaterThan(1));
      expect(find.text('4'), findsNWidgets(typed));
      expect(ctx.isAsking, isFalse);
      expect(ctx.server.requests, hasLength(asked));
      expect(ctx.platform.otherApps!.opened, isEmpty);
      await ctx.finish();
    });

    testWidgets('that stays in sight asks once, and again when it comes back', (tester) async {
      final ctx = await GuestContext.withGuests(tester);
      final request = ctx.askFor(1);
      await ctx.openPage();
      await ctx.show(request);
      await ctx.goBack();

      for (var i = 0; i < 10; i++) {
        await ctx.show(request);
      }
      expect(ctx.isAsking, isFalse);

      await ctx.settle(const Duration(seconds: 4));
      await ctx.show(request);
      expect(ctx.isAsking, isTrue);
      await ctx.finish();
    });
  });
}
