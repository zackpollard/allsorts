@TestOn('windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:client/platform/shared/folder_lock.dart';
import 'package:client/platform/windows/account_seal.dart';
import 'package:client/platform/windows/closed_files.dart';
import 'package:client/platform/windows/process_start.dart';
import 'package:client/platform/windows/windows_clock.dart';
import 'package:client/platform/windows/windows_platform.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'pretend_computer.dart';

final _security = DynamicLibrary.open('advapi32.dll');
final _becomeNobody = _security.lookupFunction<Int32 Function(IntPtr), int Function(int)>('ImpersonateAnonymousToken');
final _becomeOneself = _security.lookupFunction<Int32 Function(), int Function()>('RevertToSelf');

/// Runs [work] as someone who is not signed in to Windows.
T withoutAccount<T>(T Function() work) {
  const thisThread = -2;
  expect(_becomeNobody(thisThread), isNot(0));
  try {
    return work();
  } finally {
    _becomeOneself();
  }
}

/// For a computer with Windows. Anywhere else there is nothing to ask.
void main() {
  /// Who may do something with [entity], and whether that comes from the folder around it, as Windows writes it.
  Future<List<String>> readRules(FileSystemEntity entity) async {
    final answer = await Process.run('icacls', [entity.path]);
    final lines = '${answer.stdout}'.replaceFirst(entity.path, '').split('\n').map((line) => line.trim());
    return lines.takeWhile((line) => line.isNotEmpty).toList();
  }

  group('closeToOthers', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('closed'));
    tearDown(() => home.deleteSync(recursive: true));

    test('leaves only the account itself and the system in, whatever goes for the folder around it', () async {
      final file = File('${home.path}/settings.json')..writeAsStringSync('{}');
      expect(await readRules(file), contains(contains('(I)')), reason: 'open to whoever may read the folder around it');

      expect([closeToOthers(home), closeToOthers(file)], [true, true]);

      for (final entity in [home, file]) {
        final rules = await readRules(entity);
        expect(rules, hasLength(2), reason: '$rules');
        expect(rules, everyElement(isNot(contains('(I)'))));
        // Whoever signs in from elsewhere may have written the name in another way.
        final name = Platform.environment['USERNAME']!.toLowerCase();
        expect(rules.where((rule) => rule.toLowerCase().contains(name)), hasLength(1));
      }
      expect(await readRules(File('${home.path}/new')..createSync()), hasLength(2));
    });

    test('closes what others could read in there before, too', () async {
      final picture = File('${home.path}/pictures/one')..createSync(recursive: true);
      // This number is everyone, in every language.
      await Process.run('icacls', [home.path, '/grant', '*S-1-1-0:(OI)(CI)R', '/T']);
      expect(await readRules(picture), hasLength(greaterThan(2)));

      expect(closeToOthers(home), isTrue);

      expect(await readRules(picture), allOf(hasLength(2), everyElement(contains('(I)'))));
    });

    test('says when that cannot be', () {
      expect(closeToOthers(File('${home.path}/gone')), isFalse);
    });
  });

  group('AccountSeal', () {
    final logger = MemoryLogger();
    final sut = AccountSeal(logger);
    final plain = utf8.encode('a sign-in');
    setUp(logger.errors.clear);

    test('has something else on the disk than what was written, and gives that back', () {
      final sealed = sut.encode(plain);

      expect(latin1.decode(sealed), isNot(contains('a sign-in')));
      expect(sut.decode(sealed), plain);
      expect(logger.errors, isEmpty);
    });

    test('gives back what Windows never sealed as it is', () {
      expect(sut.decode(plain), plain);
    });

    test('leaves everything as it is while Windows has no key, and says so', () {
      final sealed = sut.encode(plain);

      final (written, read) = withoutAccount(() => (sut.encode(plain), sut.decode(sealed)));

      expect(written, plain);
      expect(read, sealed);
      expect(logger.errors, hasLength(2));
      expect(sut.decode(sealed), plain, reason: 'the key is back');
    });
  });

  test('the clock counts how long the computer has been on, finely enough for a picture', () async {
    final sut = WindowsClock();
    final before = sut.uptime;
    expect(before, greaterThan(Duration.zero));

    final watch = Stopwatch()..start();
    while (sut.uptime == before) {}
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 1)));

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect((sut.uptime - before).inMilliseconds, inInclusiveRange(20, 1000));
  });

  test('says when it was started', () {
    final age = DateTime.now().difference(readProcessStart()!);

    expect(age.inMilliseconds, inInclusiveRange(1, const Duration(minutes: 10).inMilliseconds));
  });

  test('a folder that another copy uses is refused until that one is gone', () async {
    final computer = PretendComputer();
    final other = await File('${computer.home.path}/lock').open(mode: FileMode.write);
    await other.lock();

    await expectLater(lockFolder(computer.home, patience: Duration.zero), throwsStateError);

    // The end of a copy that is just closing.
    Timer(const Duration(milliseconds: 200), other.close);
    await expectLater(lockFolder(computer.home), completes);
  });

  test('keeps sign-ins sealed, and says that nothing plays yet', () async {
    final computer = PretendComputer(answers: const {'isInHdr': false, 'isComingBack': false});
    final sut = await WindowsPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);

    await sut.store.write('token', 'secret');

    final kept = File('${computer.home.path}/data/app/settings.json').readAsBytesSync();
    expect(latin1.decode(kept), isNot(contains('secret')));
    expect(sut.deviceName, isNotEmpty);
    await expectLater(sut.player.open(Uri.parse('http://server/video')), throwsA(isA<PlayerMissing>()));
  });

  for (final (isInHdr, hdr) in [
    (false, <VideoRangeType>[]),
    (true, [VideoRangeType.hdr10, VideoRangeType.hlg]),
  ]) {
    test('has ${isInHdr ? 'HDR where the display gets it' : 'no HDR where it is switched off'}', () async {
      PretendComputer(answers: {'isInHdr': isInHdr, 'isComingBack': false});

      final sut = await WindowsPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);

      expect(sut.capabilities.hdr, hdr);
      expect(sut.capabilities.video, isNotEmpty, reason: 'nobody waits for mpv to know that');
    });
  }

  for (final isComingBack in [true, false]) {
    test('says when it was ${isComingBack ? '' : 'not '}started by the copy before it', () async {
      PretendComputer(answers: {'isInHdr': false, 'isComingBack': isComingBack});

      final sut = await WindowsPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);

      expect(sut.isComingBack, isComingBack);
    });
  }

  test('closes its window to end the app', () async {
    final computer = PretendComputer(answers: const {'isInHdr': false, 'isComingBack': false});
    final sut = await WindowsPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);

    await sut.exit();

    expect(computer.calls.last.method, 'close');
  });
}
