import '../constants.dart';
import 'version_number.dart';

/// One file of a release.
class ReleaseFile {
  const ReleaseFile({required this.size, required this.sha256});

  static ReleaseFile? read(Object? json) => switch (json) {
    {'size': final int size, 'sha256': final String sum} when size > 0 && _sum.hasMatch(sum) => ReleaseFile(
      size: size,
      sha256: sum,
    ),
    _ => null,
  };

  static final _sum = RegExp(r'^[0-9a-f]{64}$');

  final int size;
  final String sha256;

  Object toJson() => {'size': size, 'sha256': sha256};
}

/// A version that others can have, as `tool/describe_release.py` writes it down.
class Release {
  const Release({required this.version, this.news = '', this.files = const {}});

  /// Null for what does not say which version it is.
  static Release? read(Object? json) {
    if (json case {'version': final String text}) {
      final version = VersionNumber.parse(text);
      return version == null
          ? null
          : Release(
              version: version,
              news: switch (json) {
                {'news': final String news} => news.length > newsLimit ? '${news.substring(0, newsLimit)}…' : news,
                _ => '',
              },
              files: {
                if (json case {'files': final Map<String, Object?> files})
                  for (final MapEntry(:key, :value) in files.entries) key: ?ReleaseFile.read(value),
              },
            );
    }
    return null;
  }

  final VersionNumber version;

  /// What is new in it, in a line or two. Empty when nobody wrote that down.
  final String news;
  final Map<String, ReleaseFile> files;

  /// What the file for one kind of device is called, which has this [ending].
  String nameOf(String ending) => 'allsorts-$version$ending';

  Object toJson() => {
    'version': '$version',
    'news': news,
    'files': {for (final MapEntry(:key, :value) in files.entries) key: value.toJson()},
  };
}

/// Where the releases of this app are for everyone to see.
abstract interface class ReleasePage {
  /// The newest one, or null when none is out. Throws [ReleasesUnavailable].
  Future<Release?> findNewest();

  /// A file of [release] by its [name]. Ends with [ReleasesUnavailable] when it stops before all of it is here.
  Stream<List<int>> open(Release release, String name);
}

/// There is no line, or not the answer there should be.
class ReleasesUnavailable implements Exception {
  const ReleasesUnavailable(this.reason);

  final String reason;

  @override
  String toString() => reason;
}
