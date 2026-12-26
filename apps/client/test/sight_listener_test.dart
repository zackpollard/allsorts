import 'package:client/components/sight_listener.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  late FakePlatform platform;
  late List<String> heard;
  late SightListener sut;

  setUp(() {
    platform = FakePlatform()..setWindow(isThere: true);
    heard = [];
  });

  void listen() => sut = SightListener(platform, onHide: () => heard.add('hide'), onShow: () => heard.add('show'));

  testWidgets('hears once of a window that Flutter has seen go and come back too', (tester) async {
    listen();
    platform.setWindow(isThere: false);
    hideApp(tester);
    platform.setWindow(isThere: true);
    showApp(tester);

    expect(heard, ['hide', 'show']);
    sut.dispose();
  });

  testWidgets('hears that someone sees the app, when it began out of sight', (tester) async {
    hideApp(tester);
    listen();
    showApp(tester);

    expect(heard, ['show']);
    sut.dispose();
  });

  testWidgets('hears that someone sees the app again after what showed it was gone', (tester) async {
    listen();
    hideApp(tester);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.detached)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    expect(heard, ['hide', 'show']);
    sut.dispose();
  });

  for (final isKnown in [true, false]) {
    testWidgets('nobody sees an app that began with nothing to show it${isKnown ? '' : ', as it hears later'}', (
      tester,
    ) async {
      void detach() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      isKnown ? detach() : null;
      listen();
      isKnown ? null : detach();
      expect(sut.isInSight, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      expect(sut.isInSight, isTrue);
      expect(heard, isKnown ? ['show'] : ['hide', 'show']);
      sut.dispose();
    });
  }

  group('a video in a small window', () {
    testWidgets('is still seen where the app stays behind, until it is closed there', (tester) async {
      final window = platform.smallWindow = FakeSmallWindow(takesApp: false);
      listen();
      window.isOn.value = true;
      hideApp(tester);
      expect(heard, isEmpty);

      window.isOn.value = false;
      expect(heard, ['hide']);

      showApp(tester);
      expect(heard, ['hide', 'show']);
      sut.dispose();
      expect(window.isOn.listenerCount, 0);
    });

    testWidgets('that closes in front of the app has hidden nothing', (tester) async {
      final window = platform.smallWindow = FakeSmallWindow(takesApp: false);
      listen();
      window.isOn.value = true;
      hideApp(tester);
      showApp(tester);
      window.isOn.value = false;

      expect(heard, isEmpty);
      sut.dispose();
    });

    testWidgets('does not count for itself where the app is in there', (tester) async {
      platform.smallWindow = FakeSmallWindow()..isOn.value = true;
      listen();
      hideApp(tester);

      expect(heard, ['hide']);
      sut.dispose();
    });
  });

  testWidgets('hears nothing once it is over', (tester) async {
    listen();
    sut.dispose();
    platform.setWindow(isThere: false);
    hideApp(tester);
    showApp(tester);

    expect(heard, isEmpty);
    expect(platform.hasWindow!.listenerCount, 0);
  });
}
