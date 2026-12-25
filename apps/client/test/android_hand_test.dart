import 'dart:io';

import 'package:client/i18n.dart';
import 'package:client/platform/android/android_platform.dart';
import 'package:client/platform/platform.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _host = 'android/app/src/main/kotlin/org/everyfin';

/// An Android that pretends to be a phone.
class _Phone {
  _Phone(this._messenger) {
    _answer('device', {'describe': () => description, 'keepScreenOn': () => null, 'open': () => true});
    _answer('abilities', {'describe': () => throw PlatformException(code: 'failed')});
    _answer('surroundings', {'describe': () => around});
    _answer('screen', {'describe': () => screen, 'getBrightness': () => 0.5, 'getVolume': () => 0.25});
    _answer('small_window', {'enter': () => true});
    _answer('network', {'describe': () => way});
    _answer('links', {'begin': () => link});
    _answer('codes', {
      'isAllowed': () => true,
      'ask': () => 'never',
      'open': () => camera ?? (throw PlatformException(code: 'camera', message: 'Another app has it')),
    });
  }

  final TestDefaultBinaryMessenger _messenger;
  final _home = Directory.systemTemp.createTempSync('phone');
  final List<(String, Object?)> asked = [];
  final Set<String> _channels = {};
  late final Map<String, Object?> description = {
    'givenName': 'My phone',
    'maker': 'Google',
    'model': 'Pixel',
    'version': '16',
    'build': 'google/phone/phone:16/BP2A/1:user/release-keys',
    'memory': 8 << 30,
    'data': '${_home.path}/no_backup',
    'cache': '${_home.path}/cache',
    'hasYouTube': true,
    'hasSmallWindow': true,
    'hasCamera': true,
    'car': 'away',
    'isComingBack': false,
  };
  Map<String, Object?> around = {'hasPage': true, 'hasTouch': true, 'hasPointer': false, 'hasKeyboard': false};
  Map<String, Object?> screen = {'canTurn': true, 'hasVolume': true};
  Map<String, Object?> way = {'kind': 'free', 'id': '100 [1]'};

  /// What it was opened with.
  String? link;

  /// Null when it does not start.
  Map<String, Object?>? camera = {'picture': 3, 'width': 1280, 'height': 720, 'quarters': 1};

  void _answer(String name, Map<String, Object? Function()> answers) {
    _channels.add(name);
    _messenger.setMockMethodCallHandler(MethodChannel('client/$name'), (call) async {
      if (call.method != 'describe') {
        asked.add((call.method, call.arguments));
      }
      return answers[call.method]?.call();
    });
  }

  Future<AndroidPlatform> load() => AndroidPlatform.load(MemoryLogger(), http: HttpClient(), kind: DeviceKind.phone);

  /// What Android says of its own accord.
  Future<void> say(String name, String what, Object? how) => _messenger.handlePlatformMessage(
    'client/$name',
    const StandardMethodCodec().encodeMethodCall(MethodCall(what, how)),
    (_) {},
  );

  void end() {
    for (final name in _channels) {
      _messenger.setMockMethodCallHandler(MethodChannel('client/$name'), null);
    }
    _home.deleteSync(recursive: true);
  }
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late _Phone phone;
  setUp(() => phone = _Phone(messenger));
  tearDown(() => phone.end());

  Set<String?> find(String pattern, String file) => {
    for (final match in RegExp(pattern).allMatches(File(file).readAsStringSync())) match[1],
  };

  for (final (dart, kotlin) in [
    ('shared/surroundings', 'Surroundings'),
    ('android/android_screen_care', 'ScreenCare'),
    ('android/android_small_window', 'SmallWindow'),
    ('android/android_network', 'Network'),
    ('shared/host_code_reader', 'CodeReader'),
    ('shared/host_picture_chooser', 'PictureChooser'),
    ('shared/host_links', 'Links'),
  ]) {
    test('$kotlin.kt answers all that $dart.dart asks', () {
      final asked = find(r"_channel\s*\.invoke\w+(?:<.+>)?\(\s*'(\w+)'", 'lib/platform/$dart.dart');

      expect(asked, isNotEmpty);
      expect(find(r'"(\w+)"(?: ->|\) )', '$_host/$kotlin.kt'), containsAll(asked));
    });
  }

  test('ScreenCare.kt knows every way to turn', () {
    expect(
      {...find(r'"(\w+)" -> turn\.to', '$_host/ScreenCare.kt'), ScreenTurn.free.name},
      {for (final turn in ScreenTurn.values) turn.name},
    );
  });

  test('Kind.kt has names that DeviceKind has as well', () {
    final kinds = RegExp(r'enum class Kind \{([^;]+);').firstMatch(File('$_host/Kind.kt').readAsStringSync())![1]!;

    expect(
      [for (final kind in RegExp(r'\w+').allMatches(kinds)) DeviceKind.values.byName(kind[0]!.toLowerCase())],
      [DeviceKind.tv, DeviceKind.phone, DeviceKind.tablet],
    );
  });

  test('is near and carried, and used with fingers', () async {
    final sut = await phone.load();

    expect(sut.isNear, isTrue);
    expect(sut.use, DeviceUse.carried);
    expect(sut.atHand.value, (touch: true, pointer: false, keyboard: false));
    expect(sut.windowButtons.value, isNull);
  });

  test('opens every page elsewhere, also without the YouTube app', () async {
    phone.description['hasYouTube'] = false;
    final sut = await phone.load();

    expect(await sut.otherApps!.open(Uri.parse('https://media.example/web/#/quickconnect?code=483992')), isTrue);
    expect(phone.asked.single, ('open', 'https://media.example/web/#/quickconnect?code=483992'));
  });

  test(
    'opens no other app on the screen of a car, because nothing may take its picture away when that drives',
    () async {
      final sut = await phone.load();

      await phone.say('car', 'change', 'moving');
      expect(sut.otherApps, isNull);

      await phone.say('car', 'change', 'away');
      expect(sut.otherApps, isNotNull);
    },
  );

  test('can look for Chromecasts', () async {
    expect((await phone.load()).castSearch, isNotNull);
  });

  test('notices a keyboard, and that its page is gone', () async {
    final sut = await phone.load();
    await phone.say('surroundings', 'change', {...phone.around, 'hasPage': false, 'hasKeyboard': true});

    expect(sut.atHand.value.keyboard, isTrue);
    expect(sut.hasWindow!.value, isFalse);
  });

  test('turns, shows and hides the bars', () async {
    final sut = (await phone.load()).screenCare!;
    await sut.turn(ScreenTurn.lying);
    await sut.showBars(isOn: false);
    await sut.turn(ScreenTurn.free);

    expect(phone.asked, [('turn', 'lying'), ('showBars', false), ('turn', 'free')]);
  });

  test('knows that it no longer turns once it is in a window', () async {
    final sut = (await phone.load()).screenCare!;
    expect(sut.canTurn.value, isTrue);

    await phone.say('screen', 'change', {...phone.screen, 'canTurn': false});

    expect(sut.canTurn.value, isFalse);
  });

  test('changes the brightness and gives it back', () async {
    final sut = (await phone.load()).screenCare!;

    expect(await sut.getBrightness(), 0.5);
    await sut.setBrightness(0.8);
    await sut.setBrightness(null);
    expect(phone.asked.skip(1), [('setBrightness', 0.8), ('setBrightness', null)]);
  });

  test('changes how loud the device is', () async {
    final sut = (await phone.load()).screenCare!.volume!;

    expect(await sut.get(), 0.25);
    await sut.set(0.5);
    expect(phone.asked.last, ('setVolume', 0.5));
  });

  test('has no say in the volume where the device lets nobody have one', () async {
    phone.screen['hasVolume'] = false;

    expect((await phone.load()).screenCare!.volume, isNull);
  });

  test('offers the picture to a small window, and takes it back', () async {
    final sut = (await phone.load()).smallWindow!;
    await sut.offer(const Size(1920, 800));
    await sut.offer(null);

    expect(phone.asked.map((offer) => offer.$2), [
      [1920.0, 800.0],
      null,
    ]);
    expect(await sut.enter(), isTrue);
  });

  test('says when it is in the small window and when it no longer is', () async {
    final sut = (await phone.load()).smallWindow!;
    final said = <bool>[];
    sut.isOn.listen(said.add);
    await phone.say('small_window', 'change', true);
    await phone.say('small_window', 'change', false);

    expect(said, [true, false]);
  });

  test('is on the phone itself until it says that a car has it', () async {
    expect((await phone.load()).car!.state.value, CarState.away);
  });

  test('has no small window where Android has none', () async {
    phone.description['hasSmallWindow'] = false;

    expect((await phone.load()).smallWindow, isNull);
  });

  test('knows its network from the start, and hears of the next', () async {
    final sut = (await phone.load()).network!;
    expect(sut.way.value, (kind: NetworkKind.free, id: '100 [1]'));

    await phone.say('network', 'change', {'kind': 'costly', 'id': '101 [0]'});
    expect(sut.way.value, (kind: NetworkKind.costly, id: '101 [0]'));

    await phone.say('network', 'change', {'kind': 'none', 'id': ''});
    expect(sut.way.value.kind, NetworkKind.none);
  });

  test('hears what other apps open in it, first of what it was opened with', () async {
    phone.link = 'https://everyfin.org/in#one';
    final sut = (await phone.load()).links!;
    final opened = <String>[];
    await sut.begin(opened.add);
    await phone.say('links', 'open', 'https://everyfin.org/in#two');

    expect(opened, ['https://everyfin.org/in#one', 'https://everyfin.org/in#two']);
  });

  group('a picture of somebody', () {
    test('is the file that they chose, or none', () async {
      Uint8List? file = Uint8List.fromList([1, 2]);
      phone._answer('chooser', {'choose': () => file});
      final sut = (await phone.load()).pictureChooser!;

      expect(await sut.choose(), [1, 2]);
      file = null;
      expect(await sut.choose(), isNull);
    });

    test('is packed by the phone', () async {
      phone._answer('chooser', {
        'pack': () => Uint8List.fromList([9]),
      });
      final sut = (await phone.load()).pictureChooser!;

      expect(await sut.pack(Uint8List.fromList([1, 2, 3, 4]), side: 1), [9]);
      final (what, how) = phone.asked.single;
      expect(what, 'pack');
      expect(how, {
        'pixels': [1, 2, 3, 4],
        'side': 1,
      });
    });

    test('says why there is none', () async {
      phone._answer('chooser', {'choose': () => throw PlatformException(code: 'chooser', message: 'Too large')});
      final sut = (await phone.load()).pictureChooser!;

      await expectLater(
        sut.choose(),
        throwsA(isA<PictureFailure>().having((failure) => failure.reason, 'reason', 'Too large')),
      );
    });

    test('is not asked for on the screen of a car', () async {
      phone.description['car'] = 'parked';

      expect((await phone.load()).pictureChooser, isNull);
    });
  });

  group('the camera', () {
    test('is not there on a phone without one', () async {
      phone.description['hasCamera'] = false;

      expect((await phone.load()).codeReader, isNull);
    });

    test('says what it reads and how its picture stands, until it is closed', () async {
      final sut = (await phone.load()).codeReader!;
      final read = <String>[];
      final picture = await sut.open(onCode: read.add, onEnd: () {});
      expect((picture.id, picture.size, picture.quarters.value), (3, const Size(1280, 720), 1));

      await phone.say('codes', 'code', 'one');
      await phone.say('codes', 'turn', 2);
      await sut.close();
      await phone.say('codes', 'code', 'two');
      await phone.say('codes', 'turn', 0);

      expect(read, ['one']);
      expect(picture.quarters.value, 2);
      expect(phone.asked.last.$1, 'close');
    });

    test('says once that the phone has taken it away', () async {
      final sut = (await phone.load()).codeReader!;
      var ends = 0;
      await sut.open(onCode: (_) {}, onEnd: () => ends++);
      await phone.say('codes', 'end', 'Another app has the camera');
      await phone.say('codes', 'end', 'Another app has the camera');

      expect(ends, 1);
    });

    test('says why it does not start', () async {
      phone.camera = null;
      final sut = (await phone.load()).codeReader!;

      await expectLater(
        sut.open(onCode: (_) {}, onEnd: () {}),
        throwsA(isA<CameraFailure>().having((failure) => failure.reason, 'reason', 'Another app has it')),
      );
    });

    test('asks whoever holds the phone', () async {
      final sut = (await phone.load()).codeReader!;

      expect(await sut.isAllowed(), isTrue);
      expect(await sut.ask(), CameraAnswer.never);
    });
  });

  test('CodeReader.kt has answers that CameraAnswer has as well', () {
    final answers = find(r'(?:-> |success\(")"?(yes|no|never)"', '$_host/CodeReader.kt');

    expect(answers, {for (final answer in CameraAnswer.values) answer.name});
  });
}
