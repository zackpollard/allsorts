import 'dart:io';

import 'package:client/components/clock.dart';
import 'package:client/platform/shared/apple_clock.dart';
import 'package:client/platform/shared/linux_clock.dart';
import 'package:client/platform/shared/posix_clock.dart';
import 'package:client/scope.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  testWidgets('the clock shows the right time as soon as the server has told it', (tester) async {
    final ctx = TestContext(tester, const {});
    tester.platformDispatcher.localeTestValue = const Locale('en', 'GB');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.runAsync(TestContext.loadRealText);
    ctx.platform.clock.error = DateTime(1970).difference(ctx.platform.clock.now());
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ServicesScope(services: ctx.services, child: const Clock()),
      ),
    );
    expect(find.text('00:00'), findsOneWidget);

    ctx.services.clock.learn(DateTime(2026, 12, 22, 20, 14, 30).toUtc());
    await tester.pump();
    expect(find.text('20:14'), findsOneWidget);

    await tester.pump(const Duration(seconds: 30));
    expect(find.text('20:15'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('PosixClock', () {
    final PosixClock sut = Platform.isMacOS ? AppleClock() : LinuxClock();

    test('counts how long the device has been on', () async {
      final before = sut.uptime;
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(before, greaterThan(Duration.zero));
      expect((sut.uptime - before).inMilliseconds, inInclusiveRange(20, 1000));
    });

    test('moves all local times to another zone and back', () {
      addTearDown(() => sut.setTimeZone(null));
      final (winter, summer) = (DateTime.utc(2027, 1, 15, 12), DateTime.utc(2027, 7, 15, 12));
      final usual = [winter.toLocal().hour, summer.toLocal().hour];

      sut.setTimeZone(timeZones['paris']);
      expect([winter.toLocal().hour, summer.toLocal().hour], [13, 14]);

      sut.setTimeZone(timeZones['kathmandu']);
      expect([winter.toLocal().hour, winter.toLocal().minute], [17, 45]);

      sut.setTimeZone(null);
      expect([winter.toLocal().hour, summer.toLocal().hour], usual);
    });

    group('with a rule for where the device is', () {
      final (winter, summer) = (DateTime.utc(2027, 1, 15, 12), DateTime.utc(2027, 7, 15, 12));

      setUp(() => sut.setTimeZone('UTC0'));
      tearDown(() => sut.setTimeZone(null));

      PosixClock load(String? rule) => PosixClock(sinceBoot: 1, rule: rule);

      test('goes by it where the C library does not know, and returns to it', () {
        final clock = load(timeZones['paris']);
        expect([winter.toLocal().hour, summer.toLocal().hour], [13, 14]);

        clock
          ..setTimeZone(timeZones['kathmandu'])
          ..setTimeZone(null);
        expect([winter.toLocal().hour, summer.toLocal().hour], [13, 14]);
        expect(clock.hasTimeZone, isTrue);
      });

      test('believes the C library where that knows', () {
        sut.setTimeZone(timeZones['paris']);

        expect(load(timeZones['kathmandu']).hasTimeZone, isTrue);
        expect(winter.toLocal().hour, 13);
      });

      test('says that it does not know either', () => expect(load(null).hasTimeZone, isFalse));
    });

    test('can read every zone on the list', () {
      addTearDown(() => sut.setTimeZone(null));
      for (final MapEntry(key: name, value: rule) in timeZones.entries) {
        sut.setTimeZone(rule);

        final [_, sign, hours, _, minutes] = RegExp(
          r'^(?:<.+?>|[A-Z]+)()(-?)(\d+)(:(\d+))?',
        ).firstMatch(rule)!.groups([1, 2, 3, 4, 5]);
        final behind = Duration(hours: int.parse(hours!), minutes: int.parse(minutes ?? '0'));
        final winter = [
          for (final month in [1, 7]) DateTime.utc(2027, month, 15).toLocal().timeZoneOffset,
        ].reduce((a, b) => a < b ? a : b);
        expect(winter, sign == '-' ? behind : -behind, reason: name);
      }
    });
  }, skip: Platform.isWindows);
}
