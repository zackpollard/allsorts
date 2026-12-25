import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/platform/shared/computer.dart';
import 'package:client/platform/shared/computer_platform.dart';
import 'package:client/platform/shared/computer_sleep.dart';
import 'package:client/platform/shared/folder_lock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'pretend_computer.dart';

void main() {
  late PretendComputer computer;
  setUp(() => computer = PretendComputer());

  /// Another program, because a lock does not keep out the one that has it.
  Future<Process> lockElsewhere(String folder) async {
    final other = await Process.start('python3', [
      '-c',
      'import fcntl, sys; file = open(sys.argv[1], "w"); fcntl.lockf(file, fcntl.LOCK_EX); print("held", flush=True); input()',
      '$folder/lock',
    ]);
    await other.stdout.transform(utf8.decoder).first;
    return other;
  }

  group('lockFolder', () {
    test('refuses a folder that another copy uses, and takes it once that is gone', () async {
      final other = await lockElsewhere(computer.home.path);
      await expectLater(lockFolder(computer.home, patience: Duration.zero), throwsStateError);

      other.kill();
      await other.exitCode;

      await lockFolder(computer.home);
      final next = await Process.run('python3', [
        '-c',
        'import fcntl, sys; fcntl.lockf(open(sys.argv[1], "w"), fcntl.LOCK_EX | fcntl.LOCK_NB)',
        '${computer.home.path}/lock',
      ]);
      expect(next.stderr, contains('BlockingIOError'));
    }, skip: Platform.isWindows);

    test('waits for a copy that is just closing', () async {
      final other = await lockElsewhere(computer.home.path);
      Timer(const Duration(milliseconds: 200), other.kill);

      await expectLater(lockFolder(computer.home), completes);
    }, skip: Platform.isWindows);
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

  group('ComputerSleep', () {
    final answered = <String>[];
    Future<void> tell(String what) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          ComputerSleep.channel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall(what)),
          (_) => answered.add(what),
        );

    test('has the computer wait for everyone who listens, until they no longer do', () async {
      final heard = <String>[];
      final work = Completer<void>();
      final sut = ComputerSleep();
      final stop = sut.listen(onSleep: () => work.future, onWake: () => heard.add('first'));
      sut.listen(onSleep: () async {}, onWake: () => heard.add('second'));

      final sleeping = tell('sleep');
      await pumpEventQueue();
      expect(answered, isEmpty);
      work.complete();
      await sleeping;
      expect(answered, ['sleep']);

      await tell('wake');
      stop();
      await tell('wake');

      expect(heard, ['first', 'second', 'second']);
    });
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
    }, skip: Platform.isWindows);

    test('goes on with what a copy that is just closing wrote last', () async {
      final file = File('${computer.home.path}/data/app/settings.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"delay": "old"}');
      final other = await lockElsewhere(file.parent.path);

      final opening = sut.openFolders();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      file.writeAsStringSync('{"delay": "new"}');
      other.kill();

      expect((await opening).store.read('delay'), 'new');
    }, skip: Platform.isWindows);

    test('keeps settings that it cannot read beside the new ones, and says so', () async {
      final file = File('${computer.home.path}/data/app/settings.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"token": "old secret');
      final logger = MemoryLogger();

      final (:store, cache: _) = await Computer(logger, close: (_) => true).openFolders();
      await store.write('token', 'secret');

      expect(logger.errors, [allOf(contains('cannot be read'), isNot(contains('secret')))]);
      expect(File('${file.path}.unreadable').readAsStringSync(), contains('old secret'));
      expect(jsonDecode(file.readAsStringSync()), {'token': 'secret'});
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
