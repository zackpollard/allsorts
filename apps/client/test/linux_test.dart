import 'dart:convert';
import 'dart:io';

import 'package:client/platform/linux/folder_lock.dart';
import 'package:client/platform/linux/linux_device.dart';
import 'package:client/platform/linux/linux_platform.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  const channel = MethodChannel('client/device');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Directory home;
  late List<MethodCall> calls;
  PlatformException? refusal;
  Future<LinuxPlatform> load() => LinuxPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);
  setUp(() {
    home = Directory.systemTemp.createTempSync('linux');
    calls = [];
    refusal = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (refusal case final PlatformException error) {
        throw error;
      }

      return call.method == 'folders' ? {'data': '${home.path}/data/app', 'cache': '${home.path}/cache/app'} : null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    home.deleteSync(recursive: true);
  });

  group('LinuxPlatform', () {
    test('keeps what it knows in the folders of the system, closed to other people', () async {
      final sut = await load();
      await sut.store.write('token', 'secret');

      final settings = File('${home.path}/data/app/settings.json');
      expect(jsonDecode(settings.readAsStringSync()), {'token': 'secret'});
      expect([settings, settings.parent, Directory('${home.path}/cache/app')].map((it) => it.statSync().modeString()), [
        'rw-------',
        'rwx------',
        'rwx------',
      ]);
    });

    for (final (host, name) in [
      ('study', 'study'),
      ('study.fritz.box', 'study'),
      ('localhost', 'Linux'),
      ('localhost.localdomain', 'Linux'),
      ('', 'Linux'),
    ]) {
      test('calls a computer named "$host" $name', () => expect(LinuxPlatform.nameDevice(host), name));
    }
  });

  group('lockFolder', () {
    /// Another program, because a lock does not keep out the one that has it.
    Future<Process> lockElsewhere() async {
      final other = await Process.start('python3', [
        '-c',
        'import fcntl, sys; file = open(sys.argv[1], "w"); fcntl.lockf(file, fcntl.LOCK_EX); print("held", flush=True); input()',
        '${home.path}/lock',
      ]);
      await other.stdout.transform(utf8.decoder).first;
      return other;
    }

    test('refuses a folder that another copy uses, and takes it once that is gone', () async {
      final other = await lockElsewhere();
      await expectLater(lockFolder(home), throwsStateError);

      other.kill();
      await other.exitCode;

      await lockFolder(home);
      final next = await Process.run('python3', [
        '-c',
        'import fcntl, sys; fcntl.lockf(open(sys.argv[1], "w"), fcntl.LOCK_EX | fcntl.LOCK_NB)',
        '${home.path}/lock',
      ]);
      expect(next.stderr, contains('BlockingIOError'));
    });
  });

  group('LinuxDevice', () {
    final sut = LinuxDevice(MemoryLogger());

    test('has the screen stay on, and lets it go', () async {
      await sut.keepScreenOn(isOn: true);
      await sut.keepScreenOn(isOn: false);

      expect(calls.map((call) => (call.method, call.arguments)), [('keepScreenOn', true), ('keepScreenOn', false)]);
    });

    test('plays on where the screen cannot be kept on', () async {
      refusal = PlatformException(code: 'refused');

      await expectLater(sut.keepScreenOn(isOn: true), completes);
    });

    test('shows a page of the internet in the browser', () async {
      expect(await sut.open(Uri.parse('https://example.com/watch?v=1&t=2')), isTrue);

      expect(calls.single.arguments, 'https://example.com/watch?v=1&t=2');
    });

    test('says when no browser opened', () async {
      refusal = PlatformException(code: 'refused');

      expect(await sut.open(Uri.parse('https://example.com')), isFalse);
    });

    for (final address in ['file:///etc/passwd', 'steam://run/1', 'javascript:alert(1)', '/etc/passwd']) {
      test('opens nothing of this computer: $address', () async {
        expect(await sut.open(Uri.parse(address)), isFalse);
        expect(calls, isEmpty);
      });
    }
  });

  test('says that nothing plays where there is no mpv', () async {
    final sut = await load();

    await expectLater(sut.player.open(Uri.parse('http://server/video')), throwsA(isA<PlayerMissing>()));
    expect(sut.capabilities.video, isNotEmpty, reason: 'the server is asked all the same');
  });
}
