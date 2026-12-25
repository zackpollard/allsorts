import 'package:client/app_icon.dart';
import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/system_icon.dart';
import 'package:client/platform/shared/window_icon.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'pretend_computer.dart';

void main() {
  final logger = MemoryLogger();

  group('the icon of a window', () {
    late PretendComputer computer;
    late MemoryStore store;

    setUp(() {
      computer = PretendComputer();
      store = MemoryStore();
    });

    List<Object?> shown() => [for (final call in computer.calls) (call.method, call.arguments)];

    test('is the one of the program until somebody chooses, and then nothing is asked at the start', () async {
      final sut = WindowIcon(store, logger, reach: IconReach.whileOpen);
      await pumpEventQueue();

      expect(sut.icon.value, AppIcon.sunset);
      expect(shown(), isEmpty);
    });

    test('is shown at once, and again at every start', () async {
      expect(await WindowIcon(store, logger, reach: IconReach.whileOpen).choose(AppIcon.coralReef), isTrue);
      final sut = WindowIcon(store, logger, reach: IconReach.whileOpen);
      await pumpEventQueue();

      expect(sut.icon.value, AppIcon.coralReef);
      expect(shown(), [('showIcon', 'coralReef'), ('showIcon', 'coralReef')]);
    });

    test('goes back to the one of the program', () async {
      await WindowIcon(store, logger, reach: IconReach.whileOpen).choose(AppIcon.bright);

      await WindowIcon(store, logger, reach: IconReach.whileOpen).choose(AppIcon.sunset);
      final sut = WindowIcon(store, logger, reach: IconReach.whileOpen);

      expect(sut.icon.value, AppIcon.sunset);
      expect(shown().last, ('showIcon', 'sunset'));
    });

    test('is shown at every start where it is kept outside of the window, also the one of the program', () async {
      final sut = WindowIcon(store, logger, reach: IconReach.everywhere);
      await pumpEventQueue();

      expect(sut.icon.value, AppIcon.sunset);
      expect(shown(), [('showIcon', 'sunset')]);
    });

    test('stays as it is when the system refuses', () async {
      final sut = WindowIcon(store, logger, reach: IconReach.whileOpen);
      computer.refusal = PlatformException(code: 'failed');

      expect(await sut.choose(AppIcon.bright), isFalse);
      expect(sut.icon.value, AppIcon.sunset);
    });
  });

  group('an icon that the system keeps', () {
    late AppIcon kept;
    PlatformException? refusal;

    setUp(() {
      kept = AppIcon.moonlight;
      refusal = null;
    });

    SystemIcon open() => SystemIcon(
      logger,
      find: () async => refusal == null ? kept : throw refusal!,
      show: (icon) async => refusal == null ? kept = icon : throw refusal!,
    );

    test('is asked for, and not known before', () async {
      final sut = open();
      expect(sut.icon.value, isNull);

      await pumpEventQueue();

      expect(sut.icon.value, AppIcon.moonlight);
    });

    test('changes there and here', () async {
      final sut = open();

      expect(await sut.choose(AppIcon.bright), isTrue);

      expect((kept, sut.icon.value), (AppIcon.bright, AppIcon.bright));
    });

    test('that was chosen before the system has answered is not taken back by the answer', () async {
      final sut = SystemIcon(logger, find: () => Future.delayed(Duration.zero, () => kept), show: (_) async {});

      await sut.choose(AppIcon.bright);
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue();

      expect(sut.icon.value, AppIcon.bright);
    });

    test('stays as it is when the system refuses', () async {
      final sut = open();
      await pumpEventQueue();
      refusal = PlatformException(code: 'failed');

      expect(await sut.choose(AppIcon.bright), isFalse);
      expect(sut.icon.value, AppIcon.moonlight);
    });

    test('is not known where the system does not say', () async {
      refusal = PlatformException(code: 'failed');
      final sut = open();
      await pumpEventQueue();

      expect(sut.icon.value, isNull);
    });
  });
}
