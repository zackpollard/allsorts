import 'dart:convert';
import 'dart:io';

import 'package:client/platform/shared/computer.dart';
import 'package:client/platform/shared/computer_platform.dart';
import 'package:client/platform/shared/folder_lock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'pretend_computer.dart';

void main() {
  late PretendComputer computer;
  setUp(() => computer = PretendComputer());

  group('lockFolder', () {
    /// Another program, because a lock does not keep out the one that has it.
    Future<Process> lockElsewhere() async {
      final other = await Process.start('python3', [
        '-c',
        'import fcntl, sys; file = open(sys.argv[1], "w"); fcntl.lockf(file, fcntl.LOCK_EX); print("held", flush=True); input()',
        '${computer.home.path}/lock',
      ]);
      await other.stdout.transform(utf8.decoder).first;
      return other;
    }

    test('refuses a folder that another copy uses, and takes it once that is gone', () async {
      final other = await lockElsewhere();
      await expectLater(lockFolder(computer.home), throwsStateError);

      other.kill();
      await other.exitCode;

      await lockFolder(computer.home);
      final next = await Process.run('python3', [
        '-c',
        'import fcntl, sys; fcntl.lockf(open(sys.argv[1], "w"), fcntl.LOCK_EX | fcntl.LOCK_NB)',
        '${computer.home.path}/lock',
      ]);
      expect(next.stderr, contains('BlockingIOError'));
    });
  });

  group('ComputerPlatform', () {
    for (final (host, name) in [
      ('study', 'study'),
      ('study.fritz.box', 'study'),
      ('localhost', 'Linux'),
      ('localhost.localdomain', 'Linux'),
      ('', 'Linux'),
    ]) {
      test('calls a computer named "$host" $name', () {
        expect(ComputerPlatform.nameDevice(host, system: 'Linux'), name);
      });
    }
  });

  group('Computer', () {
    final sut = Computer(MemoryLogger());

    test('keeps what it knows in the folders of the system, closed to other people', () async {
      final (:store, :cache) = await sut.openFolders();
      await store.write('token', 'secret');

      final settings = File('${computer.home.path}/data/app/settings.json');
      expect(jsonDecode(settings.readAsStringSync()), {'token': 'secret'});
      expect([settings, settings.parent, cache].map((it) => it.statSync().modeString()), [
        'rw-------',
        'rwx------',
        'rwx------',
      ]);
    });

    test('has the screen stay on, and lets it go', () async {
      await sut.keepScreenOn(isOn: true);
      await sut.keepScreenOn(isOn: false);

      expect(computer.calls.map((call) => (call.method, call.arguments)), [
        ('keepScreenOn', true),
        ('keepScreenOn', false),
      ]);
    });

    test('plays on where the screen cannot be kept on', () async {
      computer.refusal = PlatformException(code: 'refused');

      await expectLater(sut.keepScreenOn(isOn: true), completes);
    });

    test('shows a page of the internet in the browser', () async {
      expect(await sut.open(Uri.parse('https://example.com/watch?v=1&t=2')), isTrue);

      expect(computer.calls.single.arguments, 'https://example.com/watch?v=1&t=2');
    });

    test('says when no browser opened', () async {
      computer.refusal = PlatformException(code: 'refused');

      expect(await sut.open(Uri.parse('https://example.com')), isFalse);
    });

    for (final address in ['file:///etc/passwd', 'steam://run/1', 'javascript:alert(1)', '/etc/passwd']) {
      test('opens nothing of this computer: $address', () async {
        expect(await sut.open(Uri.parse(address)), isFalse);
        expect(computer.calls, isEmpty);
      });
    }
  });
}
