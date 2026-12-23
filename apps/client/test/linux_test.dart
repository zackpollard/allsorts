@TestOn('!windows')
library;

import 'dart:io';

import 'package:client/platform/linux/linux_platform.dart';
import 'package:client/platform/linux/mpv_library.dart';
import 'package:client/platform/linux/sound_outputs.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'pretend_computer.dart';

void main() {
  group('readPlayerLicences', () {
    late Directory home;

    setUp(() => home = Directory.systemTemp.createTempSync('licences'));
    tearDown(() => home.deleteSync(recursive: true));

    test('says of each library where its source is, and leaves out what only builds them', () async {
      File('${home.path}/sources.txt').writeAsStringSync(
        '# name version sha256 address\n'
        'mpv 0.42.0 abc https://example.com/mpv.tar.gz\n'
        'meson 1.13.1 def https://example.com/meson.tar.gz\n',
      );
      File('${home.path}/mpv.txt').writeAsStringSync('The licence of mpv');

      final licences = await readPlayerLicences(home).toList();

      expect(licences.expand((licence) => licence.packages), ['mpv']);
      expect(licences.expand((licence) => licence.paragraphs).map((paragraph) => paragraph.text), [
        'mpv 0.42.0, https://example.com/mpv.tar.gz',
        'The licence of mpv',
      ]);
    });

    test('says where to find what was changed in a library', () async {
      File('${home.path}/sources.txt').writeAsStringSync('mpv 0.42.0 abc https://example.com/mpv.tar.gz\n');
      File('${home.path}/mpv.txt').writeAsStringSync('The licence of mpv');
      File('${home.path}/player_mpv.patch').createSync();

      final licence = (await readPlayerLicences(home).toList()).single;

      expect(licence.paragraphs.map((paragraph) => paragraph.text), [
        'mpv 0.42.0, https://example.com/mpv.tar.gz',
        'Changed for Allsorts, as ${home.path}/player_mpv.patch says. How it is built is in player.sh beside that.',
        'The licence of mpv',
      ]);
    });

    test('has none to tell where the app came without a player', () async {
      expect(await readPlayerLicences(home).toList(), isEmpty);
    });
  });

  group('findSoundOutputs', () {
    late Directory home;

    setUp(() => home = Directory.systemTemp.createTempSync('sound'));
    tearDown(() => home.deleteSync(recursive: true));

    Future<Set<String>> find({Map<String, String> environment = const {}}) =>
        findSoundOutputs(environment: {'XDG_RUNTIME_DIR': home.path, ...environment}, devices: '${home.path}/snd');

    test('finds nothing where there is nothing', () async {
      expect(await find(), isEmpty);
      expect(await find(environment: const {'PULSE_SERVER': 'tcp:elsewhere'}), isEmpty);
    });

    test('finds a loudspeaker, and takes no microphone for one', () async {
      for (final name in const ['pcmC0D3p', 'pcmC0D0c', 'controlC0']) {
        File('${home.path}/snd/$name').createSync(recursive: true);
      }

      expect(await find(), {'${home.path}/snd/pcmC0D3p'});
    });

    for (final (place, environment) in [
      ('pulse/native', const <String, String>{}),
      ('chosen', const {'PULSE_SERVER': '{1f}unix:%/chosen tcp:elsewhere'}),
      ('folder/native', const {'PULSE_RUNTIME_PATH': '%/folder'}),
    ]) {
      test('finds the sound service at $place, as long as it answers', () async {
        final path = (File('${home.path}/$place')..parent.createSync(recursive: true)).path;
        final service = await ServerSocket.bind(InternetAddress(path, type: InternetAddressType.unix), 0);
        final own = environment.map((name, value) => MapEntry(name, value.replaceAll('%', home.path)));

        expect(await find(environment: own), {path});
        await service.close();
        File(path).createSync();

        expect(await find(environment: own), isEmpty);
      });
    }
  });

  test('says that nothing plays where there is no mpv', () async {
    PretendComputer();
    final sut = await LinuxPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);

    await expectLater(sut.player.open(Uri.parse('http://server/video')), throwsA(isA<PlayerMissing>()));
    expect(sut.capabilities.video, isNotEmpty, reason: 'the server is asked all the same');
  });

  test('closes its window to end the app', () async {
    final computer = PretendComputer();
    final sut = await LinuxPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);

    await sut.exit();

    expect(computer.calls.last.method, 'close');
  });
}
