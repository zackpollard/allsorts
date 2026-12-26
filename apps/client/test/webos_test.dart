import 'dart:convert';
import 'dart:io';

import 'package:client/constants.dart';
import 'package:client/platform/webos/webos_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('webos'));
  tearDown(() => home.deleteSync(recursive: true));

  Future<WebosPlatform> load() =>
      WebosPlatform.load(MemoryLogger(), http: HttpClient(), environment: {'FLUTTER_APPDATA_HOME': home.path});

  test('does not start without a place for its data', () async {
    await expectLater(WebosPlatform.load(MemoryLogger(), http: HttpClient(), environment: const {}), throwsStateError);
  });

  testWidgets('goes back at Escape, which is the Back button of the remote', (tester) async {
    await tester.runAsync(load);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        navigatorKey: navigator,
        onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Text('first')),
      ),
    );
    navigator.currentState!.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Text('second')));
    await tester.pumpAndSettle();

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      // What the app tells itself arrives outside the test's clock.
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    await press(LogicalKeyboardKey.enter);
    expect(find.text('second'), findsOneWidget);

    await press(LogicalKeyboardKey.escape);
    expect(find.text('second'), findsNothing);
    expect(find.text('first'), findsOneWidget);
  });

  test('says in its package what the app says about itself', () {
    final info = jsonDecode(File('webos/meta/appinfo.json').readAsStringSync()) as Map<String, Object?>;

    expect(info['version'], appVersion);
    // Otherwise the TV keeps Back for itself and offers to end the app on every page.
    expect(info['disableBackHistoryAPI'], isTrue);
  });
}
