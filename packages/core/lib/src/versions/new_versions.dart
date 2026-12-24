import 'dart:async';
import 'dart:math';

import '../constants.dart';
import '../observable.dart';
import '../once.dart';
import '../ports.dart';
import '../preferences.dart';
import 'app_installer.dart';
import 'release.dart';
import 'version_notes.dart';
import 'version_number.dart';

/// What is known about new versions.
class VersionState {
  const VersionState({this.way, this.newer, this.lookedAt, this.isLooking = false, this.hasFailed = false});

  /// Null until this device was asked, and where somebody else sees to new versions, such as a shop.
  final VersionWay? way;

  /// Null as long as this one is the newest.
  final Release? newer;

  /// Null before the first answer.
  final DateTime? lookedAt;
  final bool isLooking;

  /// Whether there was no answer the last time.
  final bool hasFailed;
}

/// How far [release] has come, which somebody wants.
sealed class VersionStep {
  const VersionStep(this.release);

  final Release release;
}

/// It waits until somebody has allowed this app to install anything.
class VersionWaiting extends VersionStep {
  const VersionWaiting(super.release, this.place);

  final PermitPlace place;
}

class VersionLoading extends VersionStep {
  const VersionLoading(super.release, this.percent);

  final int percent;
}

/// The file is there, and is what it should be.
class VersionReady extends VersionStep {
  const VersionReady(super.release);
}

/// The system has it.
class VersionInstalling extends VersionStep {
  const VersionInstalling(super.release);
}

class VersionFailed extends VersionStep {
  const VersionFailed(super.release, this.problem);

  final InstallProblem problem;
}

/// Hears of new versions of this app, and puts one in the place of this one where that is possible.
///
/// Every device does that, and nobody can turn it off. So it asks for as little as it can, about once a day, and at no
/// moment in which somebody waits for something else. Whoever shows the app calls [turn] when there is such a moment.
class NewVersions {
  NewVersions({
    required String running,
    required KeyValueStore store,
    required ReleasePage page,
    required Future<VersionWay?> Function() findWay,
    required DateTime Function() now,
    required Logger logger,
  }) : _running = VersionNumber.parse(running),
       _store = store,
       _page = page,
       _findWay = Once(findWay),
       _now = now,
       _logger = logger;

  final VersionNumber? _running;
  final KeyValueStore _store;
  final ReleasePage _page;
  final Once<VersionWay?> _findWay;
  final DateTime Function() _now;
  final Logger _logger;
  late final Setting<VersionNotes> _notes = Setting.json(
    _store,
    'new_version',
    initial: const VersionNotes(),
    read: VersionNotes.read,
    write: (notes) => notes.toJson(),
  );

  /// What was found the last time is known from the start.
  late final state = Observable(_describe(way: null));

  /// Null while nobody wants one.
  final step = Observable<VersionStep?>(null);
  late final _opening = Once(_open);
  Future<void>? _looking;

  /// Whether nobody saw the last try to its end, such as when the TV was switched off.
  bool get wasInterrupted => _wasInterrupted;
  bool _wasInterrupted = false;

  /// Whether to go on at once with what somebody wanted before the app was ended.
  bool get isUnderWay => _notes.value.wish != null;

  /// Finds out what this device can do about a new version, and what became of the last one.
  Future<void> open() => _opening.get();

  Future<void> _open() async {
    final way = await _findWay.get();
    state.value = _describe(way: way);
    final wish = _notes.value.wish;
    if (way is! VersionInstalled || wish == null) {
      return;
    }

    if (state.value.newer != null && _isWithin(permitLimit, wish.permitAskedAt) && await way.installer.isPermitted()) {
      return unawaited(_load(way.installer, state.value.newer!));
    }

    _wasInterrupted = state.value.newer != null;
    _logger.debug(_wasInterrupted ? 'The new version was interrupted' : 'This is the new version');
    _note(_notes.value.copyWith(wish: () => null));
    await way.installer.clear();
  }

  /// Somebody is at a page where nothing goes on. Looks for a new version when it is time for that. Returns whether there
  /// is something to say to them.
  Future<bool> turn() async {
    // It may have gone on by itself just now, with somebody in front who knows nothing of it.
    final isResumed = isUnderWay && step.value == null;
    await open();
    if (state.value.way == null) {
      return false;
    }

    if (isResumed && step.value != null) {
      return true;
    }

    // Whoever was to allow it went away without a word, such as when somebody else is watching now.
    if (step.value is VersionWaiting) {
      step.value = null;
      _wasInterrupted = true;
      _note(_notes.value.copyWith(wish: () => null));
    }

    if (step.value case null || VersionReady() when !_isWithin(versionLookInterval, _notes.value.askedAt)) {
      await look();
    }
    return _hasNews;
  }

  bool get _hasNews => switch (step.value) {
    VersionReady() || VersionFailed() => true,
    VersionWaiting() || VersionLoading() || VersionInstalling() => false,
    null => canHave && (_wasInterrupted || !_isSaid),
  };

  /// Whether somebody can do something about a new version.
  bool get canHave => switch (state.value) {
    VersionState(way: null || VersionTold()) || VersionState(newer: null) => false,
    _ => true,
  };

  bool get _isSaid {
    final version = '${state.value.newer?.version}';
    final VersionNotes(:hopelessVersion, :saidVersion, :saidAt) = _notes.value;
    return version == hopelessVersion || (version == saidVersion && _isWithin(versionSilence, saidAt));
  }

  /// A clock that was set back says nothing about how long ago something was.
  bool _isWithin(Duration limit, DateTime? time) {
    final passed = time == null ? null : _now().difference(time);
    return passed != null && !passed.isNegative && passed < limit;
  }

  /// Asks which version is the newest one, whenever that was asked last.
  Future<void> look() => _looking ??= _look().whenComplete(() => _looking = null);

  Future<void> _look() async {
    await open();
    final way = state.value.way;
    state.value = _describe(way: way, isLooking: true);
    _note(_notes.value.copyWith(askedAt: _now()));
    var hasFailed = false;
    try {
      final newest = await _page.findNewest();
      _note(_notes.value.copyWith(lookedAt: _now(), newest: () => newest));
    } on ReleasesUnavailable catch (error) {
      _logger.debug('Nobody said which version is the newest: $error');
      hasFailed = true;
    } finally {
      state.value = _describe(way: way, hasFailed: hasFailed);
    }
    // Nobody wants what was fetched before that and is not the newest any longer.
    if (step.value case VersionReady(:final release) when release.version != state.value.newer?.version) {
      await dismiss();
    }
  }

  void _note(VersionNotes notes) => _notes.value = notes;

  VersionState _describe({required VersionWay? way, bool isLooking = false, bool hasFailed = false}) {
    final VersionNotes(:newest, :lookedAt) = _notes.value;
    return VersionState(
      way: way,
      newer: newest != null && _isNewer(newest) && _hasFileFor(way, newest) ? newest : null,
      lookedAt: lookedAt,
      isLooking: isLooking,
      hasFailed: hasFailed,
    );
  }

  bool _isNewer(Release release) => _running != null && release.version > _running;

  /// A release may have been made without this kind of device.
  static bool _hasFileFor(VersionWay? way, Release release) =>
      way is! VersionInstalled || release.files.containsKey(release.nameOf(way.installer.ending));

  /// Somebody sees the offer. Then it is quiet for a while, whatever they do about it.
  void noteSaid() {
    _wasInterrupted = false;
    _note(_notes.value.copyWith(saidVersion: '${state.value.newer!.version}', saidAt: _now()));
  }

  /// Somebody wants the new version.
  Future<void> install() async {
    final VersionState(:way, :newer) = state.value;
    if (way is! VersionInstalled || newer == null || step.value is VersionLoading || step.value is VersionInstalling) {
      return;
    }

    step.value = VersionLoading(newer, 0);
    _note(_notes.value.copyWith(wish: () => const VersionWish()));
    if (await way.installer.isPermitted()) {
      return _load(way.installer, newer);
    }

    step.value = VersionWaiting(newer, await way.installer.findPermitPlace());
  }

  /// Shows somebody where to allow it. Returns whether there was such a page.
  Future<bool> openPermitPage() async {
    final now = _now();
    _note(_notes.value.copyWith(wish: () => VersionWish(permitAskedAt: now)));
    // Android 11 ends the app the moment somebody allows it.
    await _store.flush();
    return (state.value.way! as VersionInstalled).installer.openPermitPage();
  }

  /// Somebody is back, from wherever they were. Goes on when they have allowed it.
  Future<void> comeBack() async {
    if ((step.value, state.value.way) case (
      VersionWaiting(:final release),
      VersionInstalled(:final installer),
    ) when await installer.isPermitted() && step.value is VersionWaiting) {
      await _load(installer, release);
    }
  }

  /// Fetches the newest one, which may be another by now than the one that was [offered]. Android never goes back to an
  /// older version, so nobody gets one that was withdrawn after this device last looked.
  Future<void> _load(AppInstaller installer, Release offered) async {
    if (step.value is! VersionLoading) {
      step.value = VersionLoading(offered, 0);
    }
    await look();
    final VersionState(newer: release, :hasFailed) = state.value;
    if (hasFailed || release == null) {
      return _fail(installer, offered, hasFailed ? InstallProblem.noLine : InstallProblem.withdrawn);
    }

    final problem = await _fetch(installer, release).onError<Exception>((error, stack) {
      switch (error) {
        case ReleasesUnavailable():
          _logger.debug('The new version did not arrive: $error');
          return InstallProblem.noLine;
        case NoRoomLeft():
          return InstallProblem.noRoom;
        case _:
          _logger.error('Could not fetch the new version', error, stack);
          return InstallProblem.failed;
      }
    });
    if (problem != null) {
      return _fail(installer, release, problem);
    }

    step.value = VersionReady(release);
  }

  /// Returns what is wrong, or null once the file is there and is what it should be.
  Future<InstallProblem?> _fetch(AppInstaller installer, Release release) async {
    final name = release.nameOf(installer.ending);
    final ReleaseFile(:size, :sha256) = release.files[name]!;
    if (await installer.getRoom() < size * installRoomShare) {
      return InstallProblem.noRoom;
    }

    var (received, percent) = (0, 0);
    await installer.keep(
      // Whoever sends more than there should be may never stop.
      _page.open(release, name).takeWhile((_) => received <= size).map((bytes) {
        received += bytes.length;
        final reached = min(received, size) * 100 ~/ size;
        if (reached > percent) {
          percent = reached;
          step.value = VersionLoading(release, percent);
        }
        return bytes;
      }),
    );
    if (received < size) {
      return InstallProblem.noLine;
    }

    final facts = await installer.inspect();
    return switch (facts) {
      _ when received > size || facts.sha256 != sha256 => InstallProblem.wrongFile,
      PackageFacts(fitsSystem: false) => InstallProblem.tooOld,
      _ when !facts.isThisApp || facts.version != '${release.version}' => InstallProblem.wrongFile,
      PackageFacts(hasOwnKey: false) => InstallProblem.otherKey,
      _ => null,
    };
  }

  /// Hands the file to the system, which ends the app for it.
  Future<void> finish() async {
    if ((step.value, state.value.way) case (VersionReady(:final release), VersionInstalled(:final installer))) {
      step.value = VersionInstalling(release);
      await _store.flush();
      final problem = await installer
          .install()
          .timeout(installAnswerLimit, onTimeout: () => InstallProblem.declined)
          .onError<Exception>((error, stack) {
            _logger.error('Could not hand over the new version', error, stack);
            return InstallProblem.failed;
          });
      await _fail(installer, release, problem);
    }
  }

  Future<void> _fail(AppInstaller installer, Release release, InstallProblem problem) async {
    _logger.debug('The new version was not installed: ${problem.name}');
    _note(_notes.value.copyWith(wish: () => null, hopelessVersion: problem.isFinal ? '${release.version}' : null));
    step.value = VersionFailed(release, problem);
    await installer.clear();
  }

  /// Somebody has read what there was to say, and wants nothing more of it for now. What is on its way goes on.
  Future<void> dismiss() async {
    final before = step.value;
    if (before is VersionLoading || before is VersionInstalling) {
      return;
    }

    step.value = null;
    _note(_notes.value.copyWith(wish: () => null));
    if (before is VersionReady) {
      await (state.value.way! as VersionInstalled).installer.clear();
    }
  }
}
