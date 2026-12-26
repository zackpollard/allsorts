import 'dart:io';

import 'package:client/platform/webos/tv_memory.dart';
import 'package:client/platform/webos/tv_place.dart';
import 'package:client/platform/webos/tv_services.dart';
import 'package:client/platform/webos/webos_apps.dart';
import 'package:client/platform/webos/webos_report.dart';
import 'package:client/platform/webos/webos_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'tv_bus.dart';

const _state = 'com.webos.service.tvpower/power/getPowerState';
const _screensaver = 'com.webos.service.tvpower/power/registerScreenSaverRequest';
const _screensaverAnswer = 'com.webos.service.tvpower/power/responseScreenSaverRequest';
const _launch = 'com.webos.applicationManager/launch';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TvBus bus;
  late MemoryLogger logger;
  late TvServices sut;

  setUp(() {
    bus = TvBus();
    logger = MemoryLogger();
    sut = TvServices(logger);
  });

  group('TvServices', () {
    test('asks a service and gives what it says', () async {
      bus.answers['com.example/read'] = {'returnValue': true, 'value': 4};

      expect(await sut.ask('com.example/read', {'name': 'a'}), {'returnValue': true, 'value': 4});
      expect(bus.questionsFor('com.example/read'), [
        {'name': 'a'},
      ]);
      expect(logger.lines, isEmpty);
    });

    test('gives nothing when the TV refuses, and writes down why', () async {
      expect(await sut.ask('com.example/read'), isNull);
      expect(logger.lines.single, contains('Denied method call'));
    });

    testWidgets('gives nothing when the TV never answers', (tester) async {
      bus.silent.add('com.example/read');
      final answer = sut.ask('com.example/read');
      await tester.pump(const Duration(seconds: 2));

      expect(await answer, isNull);
      expect(logger.lines.single, contains('com.example/read'));
    });

    test('gives nothing where nobody passes questions on', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
        'webOS/luna-service2/request',
        null,
      );

      expect(await sut.ask('com.example/read'), isNull);
    });

    test('follows two services and keeps their answers apart', () async {
      final heard = <String>[];
      bus.answers['com.example/one'] = {'state': 'on'};
      bus.answers['com.example/two'] = {'state': 'off'};
      sut
        ..follow('com.example/one', const {}, onAnswer: (answer) => heard.add('one ${answer['state']}'))
        ..follow('com.example/two', const {'a': 1}, onAnswer: (answer) => heard.add('two ${answer['state']}'));
      await pumpEventQueue();
      await bus.say('com.example/one', {'state': 'away'});

      expect(heard, ['one on', 'two off', 'one away']);
      expect(bus.questionsFor('com.example/two'), [
        {'a': 1, 'subscribe': true},
      ]);
    });

    test('says nothing to who follows a service that refuses', () async {
      sut.follow('com.example/one', const {}, onAnswer: (_) => fail('The TV refused'));
      await pumpEventQueue();

      expect(logger.lines.single, contains('Denied method call'));
    });
  });

  group('WebosScreen', () {
    late WebosScreen screen;

    Future<void> load() async {
      screen = WebosScreen(sut, appId: 'org.everyfin', logger: logger);
      await pumpEventQueue();
    }

    for (final (state, isOn) in [
      ('Active', true),
      ('Screen Off', true),
      ('Screen Saver', true),
      ('Active Standby', false),
      ('Suspend', false),
      ('Power Off', false),
    ]) {
      test('is ${isOn ? 'on' : 'off'} when the TV says "$state"', () async {
        await load();
        await bus.say(_state, {'state': state});

        expect(screen.hasApp.value, isOn);
      });
    }

    test('is on again after standby', () async {
      bus.answers[_state] = {'state': 'Active'};
      await load();
      final heard = <bool>[];
      screen.hasApp.listen(heard.add);
      await bus.say(_state, {'state': 'Active Standby', 'processing': 'Request Power Off'});
      await bus.say(_state, {'state': 'Active'});

      expect(heard, [false, true]);
    });

    test('is off when only the other service says so, and writes that down', () async {
      const other = 'com.webos.service.tvpower/power2/getPowerState';
      bus.answers[other] = {'state': 'Active'};
      await load();
      await bus.say(other, {'state': 'Active Standby'});
      await bus.say(other, {'returnValue': true});

      expect(screen.hasApp.value, isFalse);
      expect(logger.lines, contains('The TV says that it is Active Standby'));
    });

    test('does not have the app when it is on again with another one in front', () async {
      await load();
      final flutter = TestWidgetsFlutterBinding.instance;
      const wayOut = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
      wayOut.forEach(flutter.handleAppLifecycleStateChanged);
      await bus.say(_state, {'state': 'Active Standby'});
      await bus.say(_state, {'state': 'Active'});
      expect(screen.hasApp.value, isFalse);

      [...wayOut.reversed.skip(1), AppLifecycleState.resumed].forEach(flutter.handleAppLifecycleStateChanged);
      expect(screen.hasApp.value, isTrue);
    });

    test('counts as on when the TV does not say', () async {
      await load();

      expect(screen.hasApp.value, isTrue);
    });

    test('leaves the screensaver alone until a film plays', () async {
      await load();
      screen.keepOn(isOn: false);
      await pumpEventQueue();

      expect(bus.questionsFor(_screensaver), isEmpty);
    });

    test('keeps the screensaver off while a film plays, and lets it start afterwards', () async {
      bus.answers[_screensaver] = {'returnValue': true};
      await load();
      screen.keepOn(isOn: true);
      await pumpEventQueue();
      expect(bus.questionsFor(_screensaver), hasLength(1));
      expect(bus.questionsFor(_screensaverAnswer), isEmpty);

      await bus.say(_screensaver, {'state': 'Active', 'timestamp': '100'});
      screen.keepOn(isOn: false);
      await bus.say(_screensaver, {'state': 'Active', 'timestamp': '200'});
      screen.keepOn(isOn: true);
      await pumpEventQueue();

      expect(bus.questionsFor(_screensaverAnswer), [
        {'clientName': 'org.everyfin.video', 'ack': false, 'timestamp': '100'},
        {'clientName': 'org.everyfin.video', 'ack': true, 'timestamp': '200'},
      ]);
      expect(bus.questionsFor(_screensaver), hasLength(1));
    });
  });

  group('WebosApps', () {
    late WebosApps apps;

    setUp(() => apps = WebosApps(sut));

    test('opens a video in the app for it', () async {
      bus.answers[_launch] = {'returnValue': true};

      expect(await apps.open(Uri.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ')), isTrue);
      expect(bus.questionsFor(_launch), [
        {
          'id': 'youtube.leanback.v4',
          'params': {'contentTarget': 'https://www.youtube.com/tv?v=dQw4w9WgXcQ'},
        },
      ]);
    });

    test('opens other pages in the browser', () async {
      bus.answers[_launch] = {'returnValue': true};

      expect(await apps.open(Uri.parse('https://example.org/a')), isTrue);
      expect(bus.questionsFor(_launch).single['id'], 'com.webos.app.browser');
    });

    test('tries the browser where the app for videos is missing, and says when that fails too', () async {
      expect(await apps.open(Uri.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ')), isFalse);
      expect(
        [for (final question in bus.questionsFor(_launch)) question['id']],
        ['youtube.leanback.v4', 'com.webos.app.browser'],
      );
    });
  });

  test('reportTv writes down every answer and every refusal', () async {
    bus.answers['com.webos.service.tv.systemproperty/getSystemInfo'] = {'sdkVersion': '11.2.0'};
    await reportTv(sut, logger);

    expect(
      logger.lines,
      contains(allOf(contains('systemproperty/getSystemInfo {keys: ['), endsWith(' says {sdkVersion: 11.2.0}'))),
    );
    expect(logger.lines, contains('The TV refused com.webos.service.config/getConfigs: Denied method call'));
    expect(logger.lines, contains(startsWith('This TV: /media/internal takes no data')));
    expect(logger.lines, contains(startsWith('This TV: /etc/umediaserver/device_codec_capability_config.json cannot')));
  });

  group('readTimeZone', () {
    late Directory zones;

    setUp(() {
      zones = Directory.systemTemp.createTempSync('zones');
      Directory('${zones.path}/Europe').createSync();
      File('${zones.path}/Europe/Berlin').createSync();
    });
    tearDown(() => zones.deleteSync(recursive: true));

    for (final (name, answer, rule) in [
      ('takes the name of a zone', {'timezone': 'Europe/Berlin', 'offset': 60}, 'Europe/Berlin'),
      ('counts from the offset where the zone has no rules here', {'timezone': 'A/B', 'offset': 60}, '<+0100>-01:00'),
      ('counts to the west', {'timezone': '', 'offset': -210}, '<-0330>03:30'),
      ('counts to the east by parts of an hour', {'offset': 345}, '<+0545>-05:45'),
      ('knows nothing from an empty answer', const <String, Object?>{}, null),
    ]) {
      test(name, () => expect(readTimeZone(answer, zones: zones.path), rule));
    }

    test('asks the TV', () async {
      bus.answers['com.palm.systemservice/time/getSystemTime'] = {'offset': 0};

      expect(await findTimeZone(sut), '<+0000>-00:00');
    });
  });

  group('readMemory', () {
    late File table;

    setUp(() => table = File('${Directory.systemTemp.createTempSync('memory').path}/meminfo'));
    tearDown(() => table.parent.deleteSync(recursive: true));

    test('reads all that the TV has', () {
      table.writeAsStringSync('MemTotal:        1515616 kB\nMemFree:          100000 kB\n');

      expect(readMemory(table: table.path), 1515616 << 10);
    });

    test('takes a small TV where it may not look', () => expect(readMemory(table: table.path), 1 << 30));
  });
}
