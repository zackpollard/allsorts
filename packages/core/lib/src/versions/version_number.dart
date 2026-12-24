/// The number of a version of this app, such as 0.10.2.
class VersionNumber implements Comparable<VersionNumber> {
  const VersionNumber(this._major, this._minor, this._patch);

  /// Null for anything else than three numbers.
  static VersionNumber? parse(String text) {
    if (!_form.hasMatch(text)) {
      return null;
    }

    final [major, minor, patch] = [for (final part in text.split('.')) int.parse(part)];
    return VersionNumber(major, minor, patch);
  }

  static final _form = RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$');

  final int _major;
  final int _minor;
  final int _patch;

  @override
  int compareTo(VersionNumber other) => [
    _major.compareTo(other._major),
    _minor.compareTo(other._minor),
    _patch.compareTo(other._patch),
  ].firstWhere((difference) => difference != 0, orElse: () => 0);

  bool operator >(VersionNumber other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) => other is VersionNumber && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(_major, _minor, _patch);

  @override
  String toString() => '$_major.$_minor.$_patch';
}
