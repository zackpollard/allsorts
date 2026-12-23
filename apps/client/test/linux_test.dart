import 'dart:io';

import 'package:client/platform/linux/linux_platform.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'pretend_computer.dart';

void main() {
  group('LinuxPlatform', () {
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

  test('says that nothing plays where there is no mpv', () async {
    PretendComputer();
    final sut = await LinuxPlatform.load(MemoryLogger(), http: HttpClient(), openMpv: (_) async => null);

    await expectLater(sut.player.open(Uri.parse('http://server/video')), throwsA(isA<PlayerMissing>()));
    expect(sut.capabilities.video, isNotEmpty, reason: 'the server is asked all the same');
  });
}
