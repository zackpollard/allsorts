import 'dart:io';

import 'package:client/i18n.dart';
import 'package:client/platform/android/android_platform.dart';
import 'package:client/platform/platform.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _host = 'android/app/src/main/kotlin/io/github/zackpollard/allsorts';

/// An Android that pretends to be a phone.
class _Phone {
  _Phone(this._messenger) {
    _answer('device', {'describe': () => description, 'keepScreenOn': () => null});
    _answer('abilities', {'describe': () => throw PlatformException(code: 'failed')});
    _answer('surroundings', {'describe': () => around});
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
    'isComingBack': false,
  };
  Map<String, Object?> around = {'hasPage': true, 'hasTouch': true, 'hasPointer': false, 'hasKeyboard': false};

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

  test('notices a keyboard, and that its page is gone', () async {
    final sut = await phone.load();
    await phone.say('surroundings', 'change', {...phone.around, 'hasPage': false, 'hasKeyboard': true});

    expect(sut.atHand.value.keyboard, isTrue);
    expect(sut.hasWindow!.value, isFalse);
  });

}
