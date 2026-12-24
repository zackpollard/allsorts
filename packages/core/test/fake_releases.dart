import 'dart:async';

import 'package:core/core.dart';

const _sum = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';

/// A release with one file of 200 bytes for each of these [endings].
Release newRelease(String version, {String news = '', List<String> endings = const ['.apk']}) => Release(
  version: VersionNumber.parse(version)!,
  news: news,
  files: {for (final ending in endings) 'allsorts-$version$ending': const ReleaseFile(size: 200, sha256: _sum)},
);

class FakeReleases implements ReleasePage {
  FakeReleases([this.newest]);

  Release? newest;
  ReleasesUnavailable? problem;
  int questions = 0;
  final opened = <String>[];

  /// Set to have the answer wait.
  Completer<void>? held;

  /// What a file consists of.
  Stream<List<int>> Function() bytes = () => Stream.fromIterable([List.filled(150, 1), List.filled(50, 1)]);

  @override
  Future<Release?> findNewest() async {
    questions++;
    await held?.future;
    return problem == null ? newest : throw problem!;
  }

  @override
  Stream<List<int>> open(Release release, String name) {
    opened.add(name);
    return bytes();
  }
}

class FakeInstaller implements AppInstaller {
  final log = <String>[];
  bool isOwnerWilling = true;
  PermitPlace place = PermitPlace.list;
  int room = 1000;
  PackageFacts facts = const PackageFacts(
    sha256: _sum,
    version: '0.2.0',
    isThisApp: true,
    hasOwnKey: true,
    fitsSystem: true,
  );

  /// Never completes as long as nothing goes wrong, because the system ends the app.
  Completer<InstallProblem> answer = Completer();

  @override
  String get ending => '.apk';

  @override
  Future<bool> isPermitted() async => isOwnerWilling;

  @override
  Future<PermitPlace> findPermitPlace() async => place;

  @override
  Future<bool> openPermitPage() async {
    log.add('ask');
    return true;
  }

  @override
  Future<int> getRoom() async => room;

  @override
  Future<void> keep(Stream<List<int>> bytes) async {
    final length = await bytes.fold(0, (length, block) => length + block.length);
    log.add('keep $length');
  }

  @override
  Future<PackageFacts> inspect() async => facts;

  @override
  Future<InstallProblem> install() {
    log.add('install');
    return answer.future;
  }

  @override
  Future<void> clear() async => log.add('clear');
}
