import 'dart:io';

import 'package:client/platform/android/android_installer.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// How a new version gets onto the disk, and what the host is asked about it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('client/installer');
  late Directory folder;
  late Map<String, Object?> answers;
  final asked = <String>[];

  File findFile() => File('${folder.path}/new_version.apk');

  setUp(() {
    asked.clear();
    folder = Directory.systemTemp.createTempSync('everyfin');
    addTearDown(() => folder.deleteSync(recursive: true));
    answers = {'findFile': findFile().path};
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(channel, (call) async {
        asked.add(call.method);
        return answers[call.method];
      });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  Future<AppInstaller> find() async => ((await AndroidInstaller.findWay())! as VersionInstalled).installer;

  test('leaves new versions to a shop, or to whoever develops this', () async {
    answers['findFile'] = null;

    expect(await AndroidInstaller.findWay(), isNull);
  });

  test('keeps one file, and throws it away with what the system was handed', () async {
    final sut = await find();
    await sut.keep(Stream.fromIterable([List.filled(300, 1)]));

    await sut.keep(
      Stream.fromIterable([
        [1, 2],
        [3],
      ]),
    );
    expect(findFile().readAsBytesSync(), [1, 2, 3]);

    await sut.clear();
    await sut.clear();
    expect(findFile().existsSync(), isFalse);
    expect(asked, ['findFile', 'callBack', 'callBack']);
  });

  test('says so when the file stops coming', () async {
    final sut = await find();

    await expectLater(sut.keep(Stream.error(const ReleasesUnavailable('Gone'))), throwsA(isA<ReleasesUnavailable>()));
  });

  test('says so when the disk is full', () async {
    // Every byte that goes there is one too many.
    answers['findFile'] = '/dev/full';
    final sut = await find();

    await expectLater(sut.keep(Stream.value([1])), throwsA(isA<NoRoomLeft>()));
  }, testOn: 'linux');

  test('passes on what the host found out', () async {
    answers.addAll({
      'findPermitPlace': 'fireTv',
      'install': 'otherKey',
      'inspect': {'sha256': 'a', 'version': '0.2.0', 'isThisApp': true, 'hasOwnKey': false, 'fitsSystem': true},
    });
    final sut = await find();

    expect(await sut.findPermitPlace(), PermitPlace.fireTv);
    expect(await sut.install(), InstallProblem.otherKey);
    final PackageFacts(:sha256, :version, :isThisApp, :hasOwnKey, :fitsSystem) = await sut.inspect();
    expect((sha256, version, isThisApp, hasOwnKey, fitsSystem), ('a', '0.2.0', true, false, true));
  });

  test('calls everything as the host does', () {
    final host = File('android/app/src/main/kotlin/io/github/zackpollard/everyfin/Installer.kt').readAsStringSync();
    Set<String> findNames(String function) => RegExp('-> "([A-Za-z]+)"')
        .allMatches(host.split('fun $function(')[1].split('\n}\n')[0].split('\n    }\n')[0])
        .map((match) => match[1]!)
        .toSet();

    expect(InstallProblem.values.map((problem) => problem.name), containsAll(findNames('problemOf')));
    expect(findNames('findPermitPlace'), {for (final place in PermitPlace.values) place.name});
  });
}
