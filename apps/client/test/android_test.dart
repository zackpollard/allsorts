import 'dart:convert';
import 'dart:io';

import 'package:client/app_icon.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/android/android_platform.dart';
import 'package:client/platform/platform.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  const channel = MethodChannel('client/device');
  const abilities = MethodChannel('client/abilities');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Directory home;
  late List<MethodCall> calls;
  late Map<String, Object?> description;
  setUp(() {
    home = Directory.systemTemp.createTempSync('android');
    calls = [];
    description = {
      'givenName': 'Living room',
      'maker': 'NVIDIA',
      'model': 'SHIELD Android TV',
      'version': '11',
      'build': 'NVIDIA/mdarcy/mdarcy:11/RQ1A.210105.003/7825230:user/release-keys',
      'memory': 3 << 30,
      'data': '${home.path}/no_backup',
      'cache': '${home.path}/cache',
      'hasYouTube': true,
      'hasSmallWindow': true,
      'hasCamera': true,
      'car': null,
      'isComingBack': false,
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'describe' => description,
        'icon' => description['icon'],
        'openInYouTube' => call.arguments == 'https://www.youtube.com/watch?v=known',
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(abilities, (_) => throw PlatformException(code: 'failed'));
  });
  tearDown(() {
    messenger
      ..setMockMethodCallHandler(channel, null)
      ..setMockMethodCallHandler(abilities, null);
    home.deleteSync(recursive: true);
  });

  Future<AndroidPlatform> load() => AndroidPlatform.load(MemoryLogger(), http: HttpClient(), kind: DeviceKind.tv);

  test('keeps what it knows where the system never copies it from', () async {
    final sut = await load();
    await sut.store.write('token', 'secret');

    expect(jsonDecode(File('${home.path}/no_backup/settings.json').readAsStringSync()), {'token': 'secret'});
  });

  for (final (given, maker, model, name) in [
    ('Living room', 'NVIDIA', 'SHIELD Android TV', 'Living room'),
    (null, 'NVIDIA', 'SHIELD Android TV', 'NVIDIA SHIELD Android TV'),
    (' ', 'Sony', 'BRAVIA 4K VH2', 'Sony BRAVIA 4K VH2'),
    (null, 'Google', 'google tv streamer', 'google tv streamer'),
  ]) {
    test('calls a $maker $model that its owner named "$given" $name', () async {
      description.addAll({'givenName': given, 'maker': maker, 'model': model});

      expect((await load()).deviceName, name);
    });
  }

  test('counts every update of the device as another one', () async {
    final before = (await load()).software;
    description['build'] = 'NVIDIA/mdarcy/mdarcy:11/RQ1A.210105.003/7999999:user/release-keys';

    expect((await load()).software, isNot(before));
  });

  for (final (memory, share) in [(900, 40), (1920, 80), (2880, 120), (8192, 128)]) {
    test('has $share MB for pictures where there are $memory MB', () async {
      description['memory'] = memory << 20;

      expect((await load()).pictureMemory >> 20, share);
    });
  }

  test('has the screen stay on, and lets it go', () async {
    final sut = await load();
    await sut.keepScreenOn(isOn: true);
    await sut.keepScreenOn(isOn: false);

    expect(calls.skip(1).map((call) => (call.method, call.arguments)), [
      ('keepScreenOn', true),
      ('keepScreenOn', false),
    ]);
  });

  for (final (id, isOpen) in [('known', true), ('other', false)]) {
    test('says that the YouTube app ${isOpen ? 'opened' : 'did not open'}', () async {
      final sut = await load();

      expect(await sut.otherApps!.open(YouTubeVideo(id).page), isOpen);
    });
  }

  test('opens nothing without the YouTube app', () async {
    description['hasYouTube'] = false;

    expect((await load()).otherApps, isNull);
  });

  for (final isComingBack in [true, false]) {
    test('knows that it was ${isComingBack ? '' : 'not '}ended behind the back of whoever opens it', () async {
      description['isComingBack'] = isComingBack;

      expect((await load()).isComingBack, isComingBack);
    });
  }

  test('asks a TV for nothing that only a device in a hand has', () async {
    final sut = await load();

    expect([
      sut.screenCare,
      sut.smallWindow,
      sut.network,
      sut.castSearch,
      sut.hasWindow,
      sut.car,
    ], everyElement(isNull));
    expect(sut.isNear, isFalse);
    expect(sut.use, DeviceUse.shared);
    expect(sut.atHand.value, (touch: false, pointer: false, keyboard: false));
  });

  test('asks the system which icon it shows, and has it show another one', () async {
    description['icon'] = 'moonlight';
    final sut = (await load()).iconChoice;
    await pumpEventQueue();
    expect((sut.icon.value, sut.reach), (AppIcon.moonlight, IconReach.everywhere));

    expect(await sut.choose(AppIcon.seaGreen), isTrue);

    expect((calls.last.method, calls.last.arguments), ('showIcon', 'seaGreen'));
  });

  test('asks for no icon while it starts', () async {
    await load();
    await pumpEventQueue();

    expect(calls.map((call) => call.method), isNot(contains('icon')));
  });

  test('asks for the sound of the device before it plays', () async {
    const videos = MethodChannel('client/video');
    const sound = MethodChannel('client/sound');
    messenger
      ..setMockMethodCallHandler(videos, (call) async => calls.add(call))
      ..setMockMethodCallHandler(sound, (call) async {
        calls.add(call);
        return 'ours';
      });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(videos, null)
        ..setMockMethodCallHandler(sound, null);
    });

    final session = await (await load()).player.open(Uri.parse('http://server/video'));
    await session.play();

    expect(calls.map((call) => call.method).skip(1).take(3), ['open', 'claim', 'play']);
  });
}
