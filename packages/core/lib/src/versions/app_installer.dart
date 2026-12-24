/// What can be done on this device about a new version.
sealed class VersionWay {
  const VersionWay();
}

/// Nothing. It is only said where somebody looks for it.
class VersionTold extends VersionWay {
  const VersionTold();
}

/// Its page opens in a browser, and somebody installs it as they did with this one.
class VersionOnPage extends VersionWay {
  const VersionOnPage();
}

/// The app fetches it and hands it to the system.
class VersionInstalled extends VersionWay {
  const VersionInstalled(this.installer);

  final AppInstaller installer;
}

/// What somebody has to do so that this app may install its next version, which systems call by different names.
enum PermitPlace {
  /// Turn on the one switch of the page about this app.
  ownPage,

  /// Turn on this app in a list of all that ask for it.
  list,

  /// The same, somewhere in the options for developers of a Fire TV.
  fireTv,

  /// Let every app do it, on an Android that knows no difference between them.
  everyApp,
}

/// Why there is no new version after somebody wanted it.
enum InstallProblem {
  /// The line broke, or there was none.
  noLine,
  noRoom,

  /// Not what the release says it is.
  wrongFile,

  /// It is no longer the newest one, and neither is any other that is newer than this copy.
  withdrawn,

  /// Made with another key than this copy, so the system puts neither over the other.
  otherKey,

  /// The system of this device is too old for it.
  tooOld,

  /// Somebody said no when the system asked, or nothing at all.
  declined,
  failed;

  /// Whether nothing about it would be different the next time.
  bool get isFinal => this == otherKey || this == tooOld;
}

/// What a file turned out to be. Of one that this system cannot read there is only the sum.
class PackageFacts {
  const PackageFacts({
    required this.sha256,
    this.version = '',
    this.isThisApp = false,
    this.hasOwnKey = false,
    this.fitsSystem = false,
  });

  final String sha256;

  final String version;
  final bool isThisApp;

  /// Whether whoever made this copy of the app made that one.
  final bool hasOwnKey;
  final bool fitsSystem;
}

/// Puts another version of this app in the place of the one that runs. Keeps one file at a time.
abstract interface class AppInstaller {
  /// How the names of its files end.
  String get ending;

  /// Whether the owner of the device lets this app install anything.
  Future<bool> isPermitted();

  Future<PermitPlace> findPermitPlace();

  /// Shows where that is allowed. Returns whether there was such a page.
  Future<bool> openPermitPage();

  /// How many bytes there is room for.
  Future<int> getRoom();

  /// Writes down the file, in place of any other. Throws [NoRoomLeft].
  Future<void> keep(Stream<List<int>> bytes);

  Future<PackageFacts> inspect();

  /// Hands the file to the system, which may ask once more. When all goes well this never returns, because the system ends
  /// the app for it.
  Future<InstallProblem> install();

  /// Throws the file away, and calls back what the system was handed.
  Future<void> clear();
}
