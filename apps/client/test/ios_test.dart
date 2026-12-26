import 'dart:io';

import 'package:client/app_icon.dart';
import 'package:client/platform/shared/apple_capabilities.dart';
import 'package:client/platform/ios/ios_platform.dart';
import 'package:client/platform/platform.dart';
import 'package:client/platform/shared/computer.dart';
import 'package:client/platform/shared/device_sound.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _surroundings = MethodChannel('client/surroundings');
const _network = MethodChannel('client/network');
const _titles = MethodChannel('client/titles');
const _screen = MethodChannel('client/screen');

/// A window of an iPad, whose buttons lie over its corner.
const _windowed = {
  'hasPointer': true,
  'hasKeyboard': true,
  'windowButtons': [0.0, 0.0, 96.0, 32.0],
};

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  test('the program around the app answers all that a device is asked', () {
    Set<String?> find(String pattern, List<String> files) => {
      for (final file in files)
        for (final match in RegExp(pattern).allMatches(File(file).readAsStringSync())) match[1],
    };
    final asked = find(r"channel\s*\.invoke\w+(?:<.+>)?\('(\w+)'", [
      'lib/platform/shared/computer.dart',
      'lib/platform/ios/ios_device.dart',
    ]);
    final answered = find(r'case \("(\w+)"', ['ios/Runner/Device.swift']);

    // It says where the folders are with everything else.
    expect(answered, asked.difference({'folders'}));
  });

  Set<String?> findNames(String pattern, String file) => {
    for (final match in RegExp(pattern).allMatches(File(file).readAsStringSync())) match[1],
  };

  for (final (swift, dart) in [
    ('PictureChooser', 'host_picture_chooser'),
    ('ScreenCare', 'host_screen_care'),
    ('SmallWindow', 'host_small_window'),
    ('CodeReader', 'host_code_reader'),
  ]) {
    test('$swift.swift answers what $dart.dart asks', () {
      final asked = findNames(r"_channel\s*\.invoke\w+(?:<.+>)?\(\s*'(\w+)'", 'lib/platform/shared/$dart.dart');

      expect(asked, isNotEmpty);
      expect(
        // Only its owner changes how loud an iPhone is.
        asked.difference({'getVolume', 'setVolume'}),
        findNames(r'case \(?"(\w+)"', 'ios/Runner/$swift.swift'),
      );
    });
  }

  test('ScreenCare.swift knows every way to turn', () {
    expect(
      {...findNames(r'"(\w+)": \.(?:landscape|portrait)', 'ios/Runner/ScreenCare.swift'), ScreenTurn.free.name},
      {for (final turn in ScreenTurn.values) turn.name},
    );
  });

  test('CodeReader.swift answers with what the app knows', () {
    final swift = File('ios/Runner/CodeReader.swift').readAsStringSync();
    final answers = RegExp(r'isAllowed \? "(\w+)" : "(\w+)"').firstMatch(swift)!;

    expect(
      [for (var i = 1; i <= 2; i++) CameraAnswer.values.byName(answers[i]!)],
      [CameraAnswer.yes, CameraAnswer.never],
    );
  });

  test('the program without a window begins where the app has a beginning for it', () {
    final [entry] = [...findNames(r'Program\(entry: "(\w+)"\)', 'ios/Runner/Refresh.swift')];

    expect(File('lib/main_ios.dart').readAsStringSync(), contains("@pragma('vm:entry-point')\nvoid $entry("));
  });

  test('the program around the app speaks of the sound as the app does', () {
    final swift = File('apple/uikit/Sound.swift').readAsStringSync();
    final names = {
      for (final match in RegExp(r'\? "(\w+)" : "(\w+)"').allMatches(swift)) ...[match[1], match[2]],
      for (final match in RegExp(r'say\("(\w+)"\)').allMatches(swift)) match[1],
    };

    expect(names, {for (final claim in SoundClaim.values) claim.name});
  });

  test('the program around the app tells of the network as the app hears it', () {
    final swift = File('ios/Runner/WayOut.swift').readAsStringSync();
    final kinds = {
      for (final match in RegExp('"(${NetworkKind.values.map((kind) => kind.name).join('|')})"').allMatches(swift))
        match[1],
    };

    expect(kinds, {for (final kind in NetworkKind.values) kind.name});
    for (final word in [_network.name, 'describe', 'change', 'kind', 'id']) {
      expect(swift, contains('"$word"'));
    }
  });

  group('IosPlatform', () {
    late Directory home;
    late List<MethodCall> calls;
    late Map<String, Object?> facts;
    late Map<String, Object?> around;
    late Map<String, Object?> way;
    String? icon;

    setUp(() {
      home = Directory.systemTemp.createTempSync('ios');
      calls = [];
      facts = {
        'kind': 'iPad',
        'system': 'iPadOS 26.5',
        'memory': 8 << 30,
        'data': '${home.path}/data',
        'cache': '${home.path}/cache',
        'isComingBack': true,
        'hasCamera': true,
        'hasSmallWindow': true,
      };
      around = {'hasPointer': false, 'hasKeyboard': false, 'windowButtons': null};
      way = {'kind': 'free', 'id': 'en0 192.168.1.1'};
      messenger
        ..setMockMethodCallHandler(Computer.channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'describe' => facts,
            'icon' => icon,
            _ => null,
          };
        })
        ..setMockMethodCallHandler(_surroundings, (_) async => around)
        ..setMockMethodCallHandler(_network, (_) async => way)
        ..setMockMethodCallHandler(_screen, (_) async => {'canTurn': true, 'hasVolume': false})
        ..setMockMethodCallHandler(
          _titles,
          (call) async => call.method == 'recall'
              ? const <Object?>[]
              : {'titles': '${home.path}/titles', 'loads': '${home.path}/loads', 'free': 5 * roomToKeep, 'total': 0},
        )
        ..setMockMethodCallHandler(
          AppleAbilities.channel,
          (_) async => {'plays': <String>[], 'chips': <String>[], 'hdr': <String>[]},
        );
      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(Computer.channel, null)
          ..setMockMethodCallHandler(_surroundings, null)
          ..setMockMethodCallHandler(_network, null)
          ..setMockMethodCallHandler(_screen, null)
          ..setMockMethodCallHandler(_titles, null)
          ..setMockMethodCallHandler(AppleAbilities.channel, null);
        home.deleteSync(recursive: true);
      });
    });

    Future<IosPlatform> load() => IosPlatform.load(MemoryLogger(), http: HttpClient());

    test('is known by the kind of device, which is all that iOS tells', () async {
      final sut = await load();

      expect((sut.deviceName, sut.software, sut.isComingBack), ('iPad', 'iPadOS 26.5', true));
    });

    test('keeps what it knows in the folder that stays on this device', () async {
      await (await load()).store.write('device_id', 'abc');

      expect(File('${home.path}/data/settings.json').existsSync(), isTrue);
      expect((await load()).store.read('device_id'), 'abc');
    });

    for (final (memory, share) in [(1, 64), (3, 128), (16, 256)]) {
      test('has $share MB for pictures where there are $memory GB', () async {
        facts['memory'] = memory << 30;

        expect((await load()).pictureMemory >> 20, share);
      });
    }

    test('tells what is at hand, also after that has changed', () async {
      final sut = await load();
      expect(sut.atHand.value, (touch: true, pointer: false, keyboard: false));
      expect(sut.windowButtons.value, isNull);
      final heard = <AtHand>[];
      sut.atHand.listen(heard.add);

      await messenger.handlePlatformMessage(
        _surroundings.name,
        _surroundings.codec.encodeMethodCall(const MethodCall('changed', _windowed)),
        (_) {},
      );

      expect(heard, [(touch: true, pointer: true, keyboard: true)]);
      expect(sut.windowButtons.value, const Rect.fromLTWH(0, 0, 96, 32));
    });

    Future<void> move(Map<String, Object?> to) => messenger.handlePlatformMessage(
      _network.name,
      _network.codec.encodeMethodCall(MethodCall('change', to)),
      (_) {},
    );

    test('knows its network from the start, and hears of the next', () async {
      final sut = (await load()).network;
      expect(sut.way.value, (kind: NetworkKind.free, id: 'en0 192.168.1.1'));

      await move({'kind': 'costly', 'id': 'pdp_ip0'});

      expect(sut.way.value, (kind: NetworkKind.costly, id: 'pdp_ip0'));
    });

    test('what the server makes piece by piece waits as long as every byte costs something', () async {
      way = {'kind': 'costly', 'id': 'pdp_ip0'};
      final titles = (await load()).titles;
      final folder = titles.openFolder(findChosen: () => '');
      final sut = titles.openFetcher(folder, now: () => DateTime(2026));
      final said = <FetchProblem?>[];
      sut.reports.listen((report) => said.add(report.problem));

      FetchOrder newOrder({required bool mayCost}) => FetchOrder(
        name: 'film.mp4',
        uri: Uri.parse('http://127.0.0.1:1/film.m3u8?DeviceId=d1'),
        authorization: 'me',
        lane: FetchLane.videos,
        isInPieces: true,
        mayCost: mayCost,
      );
      await sut.want([newOrder(mayCost: false)]);
      await pumpEventQueue();
      expect(said.last, FetchProblem.costlyNetwork);

      await sut.want([newOrder(mayCost: true)]);
      await pumpEventQueue();
      expect(said.last, isNot(FetchProblem.costlyNetwork));
      await sut.want([]);
    });

    test('keeps the screen on, and opens pages in the browser', () async {
      final sut = await load();

      await sut.keepScreenOn(isOn: true);
      expect(await sut.otherApps.open(Uri.parse('https://example.org/')), isTrue);
      expect(await sut.otherApps.open(Uri.parse('tel:123')), isFalse);

      expect(calls.skip(1).map((call) => (call.method, call.arguments)), [
        ('keepScreenOn', true),
        ('open', 'https://example.org/'),
      ]);
    });

    for (final (name, own) in [(null, AppIcon.sunset), ('AppIcon-coralReef', AppIcon.coralReef)]) {
      test('has iOS keep the icon, by the name ${name ?? 'of none'} for ${own.name}', () async {
        icon = name;
        final sut = (await load()).iconChoice;
        await pumpEventQueue();
        expect(sut.icon.value, own);

        expect(await sut.choose(own), isTrue);

        expect((calls.last.method, calls.last.arguments), ('showIcon', name));
      });
    }

    test('has a small window that leaves the app where it is, and leaves the sound to the keys', () async {
      final sut = await load();

      expect(sut.smallWindow!.takesApp, isFalse);
      expect((sut.screenCare.canTurn.value, sut.screenCare.volume), (true, null));
      expect(sut.codeReader, isNotNull);
    });

    test('has neither a camera nor a small window where the device has none', () async {
      facts.addAll({'hasCamera': false, 'hasSmallWindow': false});
      final sut = await load();

      expect((sut.codeReader, sut.smallWindow), (null, null));
    });

    test('does not close itself, as no app for iOS does', () async {
      await (await load()).exit();

      expect(calls.map((call) => call.method), ['describe']);
    });
  }, skip: Platform.isWindows);
}
