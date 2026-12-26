import 'dart:convert';
import 'dart:io';

import 'package:client/constants.dart';
import 'package:client/platform/webos/development_log.dart';
import 'package:client/platform/webos/webos_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'tv_bus.dart';

void main() {
  test('A development build writes down what it prints, now and later', () async {
    final log = StringBuffer();
    await withDevelopmentLog(() async {
      debugPrint('at once');
      await Future<void>.delayed(Duration.zero);
      debugPrint('later');
    }, sink: log);

    expect(log.toString(), 'flutter: at once\nflutter: later\n');
  });

  late Directory home;
  late TvBus bus;

  setUp(() {
    home = Directory.systemTemp.createTempSync('webos');
    bus = TvBus();
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<WebosPlatform> load() =>
      WebosPlatform.load(MemoryLogger(), http: HttpClient(), environment: {'FLUTTER_APPDATA_HOME': home.path});

  test('does not start without a place for its data', () async {
    await expectLater(WebosPlatform.load(MemoryLogger(), http: HttpClient(), environment: const {}), throwsStateError);
  });

  test('is called like the TV, and says what runs on it', () async {
    bus.answers['com.webos.service.tv.systemproperty/getSystemInfo'] = {
      'modelName': 'OLED55C5ELB',
      'sdkVersion': '11.2.0',
      'firmwareVersion': '33.20.71',
    };
    final sut = await load();

    expect(sut.deviceName, 'LG TV OLED55C5ELB');
    expect(sut.software, startsWith('11.2.0 33.20.71 '));
  });

  test('starts on a TV that answers no question', () async {
    final sut = await load();

    expect(sut.deviceName, 'LG TV');
    expect(sut.software, Platform.operatingSystemVersion);
    expect(sut.capabilities.isReported, isFalse);
    expect(sut.hasWindow.value, isTrue);
  });

  test('keeps what it is given in the place that the TV names', () async {
    await (await load()).store.write('device_id', 'abc');

    expect((await load()).store.read('device_id'), 'abc');
    expect(home.listSync(), isNotEmpty);
  });

  test('gives pictures no more than the other TVs do', () async {
    expect((await load()).pictureMemory >> 20, inInclusiveRange(40, 80));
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
    // Videos are behind the app.
    expect(info['transparent'], isTrue);
  });

  for (final (field, width, height) in [('icon', 80, 80), ('largeIcon', 130, 130), ('splashBackground', 1920, 1080)]) {
    test('has the picture for "$field" in the size that LG wants', () {
      final info = jsonDecode(File('webos/meta/appinfo.json').readAsStringSync()) as Map<String, Object?>;
      final picture = File('webos/meta/${info[field]}').readAsBytesSync().buffer.asByteData();

      expect((picture.getUint32(16), picture.getUint32(20)), (width, height));
    });
  }
}
