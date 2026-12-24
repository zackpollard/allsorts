import 'dart:async';

import 'package:client/app.dart';
import 'package:client/components/broken_view.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/scope.dart';
import 'package:client/start.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  group('startApp', () {
    Future<TestContext> start(
      WidgetTester tester,
      Future<Services> Function(Services services) load, {
      DeviceKind on = DeviceKind.tv,
      Size screen = const Size(1200, 675),
    }) async {
      final ctx = TestContext(tester, {});
      thisDevice = on;
      addTearDown(() => thisDevice = DeviceKind.other);
      tester.view
        ..physicalSize = screen * 1.6
        ..devicePixelRatio = 1.6;
      addTearDown(tester.view.reset);
      await tester.runAsync(TestContext.loadRealText);
      unawaited(startApp(() => load(ctx.services), logger: ctx.logger));
      await ctx.settle();
      return ctx;
    }

    testWidgets('shows the app', (tester) async {
      final ctx = await start(tester, (services) async => services);

      expect(find.byType(ClientApp), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says what is in the way, and tries again', (tester) async {
      var isBroken = true;
      final ctx = await start(tester, (services) async => isBroken ? throw StateError('no directory') : services);

      expect(find.textContaining('could not start'), findsOneWidget);
      expect(find.textContaining('no directory'), findsOneWidget);
      expect(find.textContaining(appVersion), findsOneWidget);
      expect(ctx.logger.errors.single, contains('no directory'));
      await ctx.shoot('start_failure');

      await ctx.press([select]);
      expect(find.textContaining('could not start'), findsOneWidget);

      isBroken = false;
      await ctx.press([select]);
      expect(find.byType(ClientApp), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has a button that copies all that at a desk', (tester) async {
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      var isBroken = true;
      final ctx = await start(
        tester,
        on: DeviceKind.computer,
        (services) async => isBroken ? throw StateError('no directory') : services,
      );
      expect(find.textContaining('photo'), findsNothing);

      await tester.tap(find.text('Copy'));
      await ctx.settle();
      expect(copied, 'Bad state: no directory\n$appName $appVersion');
      expect(find.text('Copied'), findsOneWidget);
      await ctx.shoot('start_failure_at_desk');

      isBroken = false;
      await ctx.press([left, select]);
      expect(find.byType(ClientApp), findsOneWidget);
      await ctx.finish();
    });

    for (final (kind, screen) in const [
      (DeviceKind.phone, Size(402, 874)),
      (DeviceKind.tablet, Size(820, 1180)),
      (DeviceKind.other, Size(402, 874)),
    ]) {
      testWidgets('can be tried again with a finger, in letters that can be read in a hand: ${kind.name}', (
        tester,
      ) async {
        var isBroken = true;
        final ctx = await start(
          tester,
          on: kind,
          screen: screen,
          (services) async => isBroken ? throw StateError('no directory') : services,
        );
        final message = tester.getRect(find.textContaining('could not start'));
        expect(message.width, greaterThan(200));
        await ctx.shoot('start_failure_on_${kind.name}');

        isBroken = false;
        await tester.tap(find.text('Try again'));
        await ctx.settle();

        expect(find.byType(ClientApp), findsOneWidget);
        await ctx.finish();
      });
    }

    testWidgets('gives up on a device that never answers', (tester) async {
      final ctx = await start(tester, (_) => Completer<Services>().future);
      expect(find.textContaining('could not start'), findsNothing);

      await ctx.settle(startLimit);

      expect(find.textContaining('could not start'), findsOneWidget);
    });
  });

  group('BrokenView', () {
    Widget breakHere(BuildContext context) => throw StateError('broken');

    /// The test wants the usual one back at its end.
    Future<void> withBrokenView(Future<void> Function() build) async {
      final usual = ErrorWidget.builder;
      ErrorWidget.builder = (_) => const BrokenView();
      await build();
      ErrorWidget.builder = usual;
    }

    testWidgets('takes the place of a page, which Back still leaves', (tester) async {
      final ctx = TestContext(tester, {});
      await ctx.start();
      final navigator = Navigator.of(tester.element(find.text('Film 1').first));
      await withBrokenView(() {
        unawaited(navigator.push(screenRoute<void>(Builder(builder: breakHere))));
        return ctx.settle();
      });

      expect(tester.takeException(), isStateError);
      expect(find.textContaining('Something went wrong here'), findsOneWidget);
      await ctx.shoot('broken_page');

      await ctx.press([down, select]);
      await ctx.back();
      expect(find.byType(BrokenView), findsNothing);
      await ctx.finish();
    });

    testWidgets('is only a sign where there is no room, or no end to it', (tester) async {
      await withBrokenView(
        () => tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [Builder(builder: breakHere)],
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNotNull);
      expect(find.byType(Icon), findsOneWidget);
      expect(find.byType(Text), findsNothing);
    });
  });
}
