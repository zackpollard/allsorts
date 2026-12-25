import 'dart:async';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fake_releases.dart';
import 'fake_time.dart';
import 'fakes.dart';

const _day = Duration(days: 1);

void main() {
  late FakeTime time;
  late MemoryStore store;
  late FakeReleases page;
  late FakeInstaller installer;
  late VersionWay? way;

  /// The app is started, as [running].
  NewVersions start({String running = '0.1.0', DateTime Function()? now}) => NewVersions(
    running: running,
    store: store,
    page: page,
    findWay: () async => way,
    now: now ?? time.now,
    logger: MemoryLogger(),
  );

  setUp(() {
    time = FakeTime();
    store = MemoryStore();
    page = FakeReleases(newRelease('0.2.0', news: 'Films start sooner.'));
    installer = FakeInstaller();
    way = VersionInstalled(installer);
  });

  /// Runs [body] on a clock that only moves when told to.
  void withTime(String name, Future<void> Function() body) => test(name, () => time.run(body));

  group('versions', () {
    for (final (newer, older) in [('0.2.0', '0.1.9'), ('0.10.0', '0.9.0'), ('1.0.0', '0.99.99'), ('0.1.10', '0.1.2')]) {
      test('$newer is newer than $older', () {
        expect(VersionNumber.parse(newer)! > VersionNumber.parse(older)!, isTrue);
        expect(VersionNumber.parse(older)! > VersionNumber.parse(newer)!, isFalse);
      });
    }

    test('a version is not newer than itself', () {
      expect(VersionNumber.parse('0.1.0')! > VersionNumber.parse('0.1.0')!, isFalse);
      expect(VersionNumber.parse('0.1.0'), VersionNumber.parse('0.1.0'));
    });

    for (final text in ['', '1.2', '1.2.3.4', 'v1.2.3', '1.2.3-beta', '0.1.1 (development)', '1.2.99999999']) {
      test('"$text" is no version', () => expect(VersionNumber.parse(text), isNull));
    }
  });

  group('what is written about a release', () {
    test('is read as it was written', () {
      final release = Release.read(newRelease('0.2.0', news: 'Films start sooner.').toJson())!;

      expect('${release.version}', '0.2.0');
      expect(release.news, 'Films start sooner.');
      expect(release.files[release.nameOf('.apk')]!.size, 200);
    });

    for (final json in [
      null,
      'text',
      <Object>[],
      <String, Object?>{},
      {'version': 2},
      {'version': 'two'},
    ]) {
      test('says nothing as $json', () => expect(Release.read(json), isNull));
    }

    test('goes without files that cannot be told from others', () {
      final release = Release.read({
        'version': '0.2.0',
        'news': 3,
        'files': {
          'short': {'size': 1, 'sha256': 'abc'},
          'empty': {'size': 0, 'sha256': 'a' * 64},
          'unknown': 'file',
          'right': {'size': 1, 'sha256': 'a' * 64},
        },
      })!;

      expect(release.files.keys, ['right']);
      expect(release.news, isEmpty);
    });

    test('is cut off where nobody reads on', () {
      expect(Release.read({'version': '0.2.0', 'news': 'a' * 1000})!.news, hasLength(newsLimit + 1));
    });
  });

  group('looks for a new version', () {
    withTime('about once a day', () async {
      final sut = start();
      await sut.turn();
      await time.pass(const Duration(hours: 19));
      await sut.turn();
      expect(page.questions, 1);

      await time.pass(const Duration(hours: 1));
      await sut.turn();
      expect(page.questions, 2);
    });

    withTime('no sooner after the app was started again', () async {
      await start().turn();
      await time.pass(const Duration(hours: 2));
      await start().turn();

      expect(page.questions, 1);
    });

    withTime('quietly again the next day when there was no line', () async {
      page.problem = const ReleasesUnavailable('No line');
      final sut = start();

      expect(await sut.turn(), isFalse);
      expect(await sut.turn(), isFalse);
      expect(page.questions, 1);
      expect(sut.state.value.lookedAt, isNull);
      expect(sut.state.value.hasFailed, isTrue);

      page.problem = null;
      await time.pass(_day);
      expect(await sut.turn(), isTrue);
      expect(sut.state.value.lookedAt, time.now());
      expect(sut.state.value.hasFailed, isFalse);
    });

    withTime('at once when somebody wants to know, and only once at a time', () async {
      final sut = start();
      await sut.turn();
      page.held = Completer();

      final both = [sut.look(), sut.look()].wait;
      await time.settle();
      expect(sut.state.value.isLooking, isTrue);
      page.held!.complete();
      await both;

      expect(page.questions, 2);
      expect(sut.state.value.isLooking, isFalse);
    });

    withTime('again when the clock was set back meanwhile', () async {
      await start(now: () => DateTime.utc(2090)).turn();
      await start().turn();

      expect(page.questions, 2);
    });

    withTime('never when it came from a shop', () async {
      way = null;
      final sut = start();

      expect(await sut.turn(), isFalse);
      await time.pass(_day);
      expect(await sut.turn(), isFalse);
      expect(page.questions, 0);
    });

    test('with nothing that was kept in another form', () async {
      for (final kept in ['{', '[]', '{"askedAt": 3, "newest": 4, "saidVersion": 5, "wish": 6}']) {
        store.values['new_version'] = kept;
        expect(await start().turn(), isTrue);
      }
    });
  });

  group('says that a version is there', () {
    withTime('once, and after a week again', () async {
      final sut = start();
      expect(await sut.turn(), isTrue);
      sut.noteSaid();
      await sut.dismiss();

      expect(await sut.turn(), isFalse);
      await time.pass(const Duration(days: 6));
      expect(await start().turn(), isFalse);
      await time.pass(_day);
      expect(await start().turn(), isTrue);
    });

    withTime('at once for the next one', () async {
      final sut = start();
      await sut.turn();
      sut.noteSaid();
      page.newest = newRelease('0.3.0');
      await time.pass(_day);

      expect(await sut.turn(), isTrue);
      expect('${sut.state.value.newer!.version}', '0.3.0');
    });

    withTime('until somebody has seen it', () async {
      expect(await start().turn(), isTrue);
      expect(await start().turn(), isTrue);
      expect(page.questions, 1);
    });

    for (final (what, newest) in [
      ('the same', newRelease('0.1.0')),
      ('an older one', newRelease('0.0.9')),
      ('one without a file for this device', newRelease('0.2.0', endings: ['.dmg'])),
      ('none', null),
    ]) {
      withTime('never when the newest is $what', () async {
        page.newest = newest;
        final sut = start();

        expect(await sut.turn(), isFalse);
        expect(sut.state.value.newer, isNull);
        expect(sut.state.value.lookedAt, time.now());
      });
    }

    withTime('no longer once this is it', () async {
      await start().turn();
      final sut = start(running: '0.2.0');

      expect(await sut.turn(), isFalse);
      expect(sut.state.value.newer, isNull);
    });

    withTime('only where somebody looks for it, on a device that cannot do anything about it', () async {
      way = const VersionTold();
      page.newest = newRelease('0.2.0', endings: []);
      final sut = start();

      expect(await sut.turn(), isFalse);
      expect('${sut.state.value.newer!.version}', '0.2.0');
      expect(sut.canHave, isFalse);
    });

    withTime('on a device that opens its page', () async {
      way = const VersionOnPage();
      page.newest = newRelease('0.2.0', endings: []);

      expect(await start().turn(), isTrue);
    });
  });

  group('installs a version', () {
    Future<NewVersions> startOffered() async {
      final sut = start();
      await sut.turn();
      sut.noteSaid();
      return sut;
    }

    withTime('by fetching it, looking into it and handing it to the system', () async {
      final sut = await startOffered();
      final steps = <int>[];
      sut.step.listen((step) => step is VersionLoading ? steps.add(step.percent) : null);

      await sut.install();
      expect(page.opened, ['everyfin-0.2.0.apk']);
      expect(steps, [0, 75, 100]);
      expect(sut.step.value, isA<VersionReady>());

      unawaited(sut.finish());
      await time.settle();
      expect(sut.step.value, isA<VersionInstalling>());
      expect(installer.log, ['keep 200', 'install']);
    });

    withTime('once, however often somebody presses', () async {
      final sut = await startOffered();

      await [sut.install(), sut.install()].wait;
      expect(installer.log, ['keep 200']);
    });

    withTime('as it is on the page by then', () async {
      final sut = await startOffered();
      page.newest = newRelease('0.2.1');
      installer.facts = _facts(version: '0.2.1');

      await sut.install();
      expect(page.opened, ['everyfin-0.2.1.apk']);
      expect('${sut.step.value!.release.version}', '0.2.1');
      expect(sut.step.value, isA<VersionReady>());
    });

    for (final (what, newest) in [('an older one is the newest again', newRelease('0.1.0')), ('none is out', null)]) {
      withTime('not when it was withdrawn meanwhile and $what', () async {
        final sut = await startOffered();
        page.newest = newest;

        await sut.install();
        expect((sut.step.value! as VersionFailed).problem, InstallProblem.withdrawn);
        expect(page.opened, isEmpty);
        expect(sut.canHave, isFalse);

        // Whoever made it may think again.
        await sut.dismiss();
        expect(await sut.turn(), isFalse);
        page.newest = newRelease('0.2.0');
        await time.pass(const Duration(days: 8));
        expect(await sut.turn(), isTrue);
      });

      withTime('not when it was withdrawn after it was fetched and $what', () async {
        final sut = await startOffered();
        await sut.install();
        page.newest = newest;
        await time.pass(_day);

        expect(await sut.turn(), isFalse);
        expect(sut.step.value, isNull);
        expect(installer.log, ['keep 200', 'clear']);
      });
    }

    withTime('and offers the next one instead of what was fetched before that', () async {
      final sut = await startOffered();
      await sut.install();
      page.newest = newRelease('0.3.0');
      await time.pass(_day);

      expect(await sut.turn(), isTrue);
      expect(sut.step.value, isNull);
      expect('${sut.state.value.newer!.version}', '0.3.0');
      expect(installer.log, ['keep 200', 'clear']);
    });

    withTime('also when nobody says a day later what is the newest', () async {
      final sut = await startOffered();
      await sut.install();
      page.problem = const ReleasesUnavailable('No line');
      await time.pass(_day);

      expect(await sut.turn(), isTrue);
      expect(sut.step.value, isA<VersionReady>());
    });

    for (final (what, problem, arrange) in <(String, InstallProblem, void Function())>[
      ('there is no room', InstallProblem.noRoom, () => installer.room = 599),
      ('there is no room any more', InstallProblem.noRoom, () => page.bytes = () => Stream.error(const NoRoomLeft())),
      (
        'the line breaks',
        InstallProblem.noLine,
        () => page.bytes = () => Stream.error(const ReleasesUnavailable('Gone')),
      ),
      (
        'less arrives than was announced',
        InstallProblem.noLine,
        () => page.bytes = () => Stream.value(List.filled(199, 1)),
      ),
      (
        'more and more arrives',
        InstallProblem.wrongFile,
        () => page.bytes = () => Stream.fromIterable(Iterable.generate(1 << 30, (_) => List.filled(100, 1))),
      ),
      (
        'something else arrives',
        InstallProblem.wrongFile,
        () => installer.facts = const PackageFacts(
          sha256: 'other',
          version: '0.2.0',
          isThisApp: true,
          hasOwnKey: true,
          fitsSystem: true,
        ),
      ),
      ('it is another app', InstallProblem.wrongFile, () => installer.facts = _facts(isThisApp: false)),
      ('it is another version', InstallProblem.wrongFile, () => installer.facts = _facts(version: '0.1.0')),
      ('somebody else made it', InstallProblem.otherKey, () => installer.facts = _facts(hasOwnKey: false)),
      ('the system is too old', InstallProblem.tooOld, () => installer.facts = _facts(fitsSystem: false)),
      (
        'the disk says no',
        InstallProblem.failed,
        () => page.bytes = () => Stream.error(const FormatException('Something else')),
      ),
    ]) {
      withTime('not when $what', () async {
        arrange();
        final sut = await startOffered();

        await sut.install();
        expect((sut.step.value! as VersionFailed).problem, problem);
        expect(installer.log, isNot(contains('install')));
        expect(installer.log.last, 'clear');

        // It is said once, and nothing goes on by itself.
        await sut.dismiss();
        expect(await sut.turn(), isFalse);
        expect(await start().turn(), isFalse);
        expect(page.opened.length, lessThan(2));

        // What can never be is not offered every week.
        await time.pass(const Duration(days: 8));
        expect(await start().turn(), !problem.isFinal);
      });
    }

    withTime('not when nobody answers any longer', () async {
      final sut = await startOffered();
      page.problem = const ReleasesUnavailable('No line');

      await sut.install();
      expect((sut.step.value! as VersionFailed).problem, InstallProblem.noLine);
      expect(page.opened, isEmpty);
    });

    withTime('not when somebody says no to the system', () async {
      final sut = await startOffered();
      await sut.install();
      installer.answer.complete(InstallProblem.declined);
      await sut.finish();

      expect((sut.step.value! as VersionFailed).problem, InstallProblem.declined);
      expect(installer.log, ['keep 200', 'install', 'clear']);
    });

    withTime('not when it cannot be handed over', () async {
      final sut = await startOffered();
      await sut.install();
      final end = sut.finish();
      installer.answer.completeError(const FormatException('No such file'));
      await end;

      expect((sut.step.value! as VersionFailed).problem, InstallProblem.failed);
    });

    withTime('not when the system says nothing for minutes', () async {
      final sut = await startOffered();
      await sut.install();
      final end = sut.finish();
      await time.pass(installAnswerLimit);
      await end;

      expect((sut.step.value! as VersionFailed).problem, InstallProblem.declined);
    });

    withTime('later, when nobody waited for the file', () async {
      final sut = await startOffered();
      final install = sut.install();
      await sut.dismiss();
      expect(sut.step.value, isA<VersionLoading>());
      await install;

      expect(await sut.turn(), isTrue);
      expect(installer.log, ['keep 200']);

      await sut.dismiss();
      expect(installer.log, ['keep 200', 'clear']);
      expect(await sut.turn(), isFalse);
    });

    withTime('once somebody has allowed it', () async {
      installer.isOwnerWilling = false;
      final sut = await startOffered();
      await sut.install();
      expect((sut.step.value! as VersionWaiting).place, PermitPlace.list);

      expect(await sut.openPermitPage(), isTrue);
      await sut.comeBack();
      expect(sut.step.value, isA<VersionWaiting>());
      expect(page.opened, isEmpty);

      installer.isOwnerWilling = true;
      await sut.comeBack();
      expect(sut.step.value, isA<VersionReady>());
    });

    withTime('only when asked again, after whoever was to allow it went away without a word', () async {
      installer.isOwnerWilling = false;
      final sut = await startOffered();
      await sut.install();
      expect(sut.step.value, isA<VersionWaiting>());

      expect(await sut.turn(), isTrue);
      expect(sut.step.value, isNull);
      expect(sut.wasInterrupted, isTrue);
      expect(sut.isUnderWay, isFalse);

      // From then on everything is as always.
      sut.noteSaid();
      await sut.dismiss();
      expect(await sut.turn(), isFalse);
      page.newest = newRelease('0.3.0');
      await time.pass(_day);
      expect(await sut.turn(), isTrue);
    });

    withTime('by itself after the system ended the app for allowing it', () async {
      installer.isOwnerWilling = false;
      final before = await startOffered();
      await before.install();
      await before.openPermitPage();
      installer.isOwnerWilling = true;

      final sut = start();
      expect(sut.isUnderWay, isTrue);
      expect(await sut.turn(), isTrue);
      await time.settle();
      expect(sut.step.value, isA<VersionReady>());
    });

    for (final (what, wait, isWilling) in [
      ('nobody allowed it', Duration.zero, false),
      ('that was long ago', permitLimit, true),
    ]) {
      withTime('not by itself after a new start when $what', () async {
        installer.isOwnerWilling = false;
        final before = await startOffered();
        await before.install();
        await before.openPermitPage();
        installer.isOwnerWilling = isWilling;
        await time.pass(wait);

        final sut = start();
        expect(await sut.turn(), isTrue);
        expect(sut.step.value, isNull);
        expect(sut.wasInterrupted, isTrue);
        expect(page.opened, isEmpty);
      });
    }

    withTime('only when asked again, after the TV was switched off in the middle', () async {
      final before = await startOffered();
      await before.install();
      unawaited(before.finish());
      await time.settle();
      installer.log.clear();

      final sut = start();
      expect(await sut.turn(), isTrue);
      expect(sut.wasInterrupted, isTrue);
      expect(sut.step.value, isNull);
      expect(installer.log, ['clear']);

      sut.noteSaid();
      await sut.dismiss();
      expect(await sut.turn(), isFalse);
      expect(await start().turn(), isFalse);
    });

    withTime('and throws the file away once it is the new one', () async {
      final before = await startOffered();
      await before.install();
      unawaited(before.finish());
      await time.settle();
      installer.log.clear();

      final sut = start(running: '0.2.0');
      expect(await sut.turn(), isFalse);
      expect(sut.wasInterrupted, isFalse);
      expect(installer.log, ['clear']);
      expect(start(running: '0.2.0').isUnderWay, isFalse);
    });
  });
}

PackageFacts _facts({String version = '0.2.0', bool isThisApp = true, bool hasOwnKey = true, bool fitsSystem = true}) =>
    PackageFacts(
      sha256: newRelease(version).files.values.first.sha256,
      version: version,
      isThisApp: isThisApp,
      hasOwnKey: hasOwnKey,
      fitsSystem: fitsSystem,
    );
