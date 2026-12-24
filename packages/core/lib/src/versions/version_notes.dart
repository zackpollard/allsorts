import 'release.dart';

/// Somebody wanted a version, and nobody has heard yet what came of it.
class VersionWish {
  const VersionWish({this.permitAskedAt});

  static VersionWish? read(Object? json) =>
      json is Map<String, Object?> ? VersionWish(permitAskedAt: _readTime(json['permitAskedAt'])) : null;

  /// When somebody went off to allow it. Some systems end the app the moment they do.
  final DateTime? permitAskedAt;

  Object toJson() => {'permitAskedAt': ?permitAskedAt?.toUtc().toIso8601String()};
}

/// What a device keeps about new versions from one start to the next.
class VersionNotes {
  const VersionNotes({
    this.askedAt,
    this.lookedAt,
    this.newest,
    this.saidVersion,
    this.saidAt,
    this.hopelessVersion,
    this.wish,
  });

  static VersionNotes? read(Object? json) => json is Map<String, Object?>
      ? VersionNotes(
          askedAt: _readTime(json['askedAt']),
          lookedAt: _readTime(json['lookedAt']),
          newest: Release.read(json['newest']),
          saidVersion: _readText(json['saidVersion']),
          saidAt: _readTime(json['saidAt']),
          hopelessVersion: _readText(json['hopelessVersion']),
          wish: VersionWish.read(json['wish']),
        )
      : null;

  /// The last time it asked, and the last time it got an answer.
  final DateTime? askedAt;
  final DateTime? lookedAt;

  /// The one that was out then.
  final Release? newest;

  /// The one that was offered last, and when.
  final String? saidVersion;
  final DateTime? saidAt;

  /// One that this device can never have.
  final String? hopelessVersion;
  final VersionWish? wish;

  /// A function is for what may also become null.
  VersionNotes copyWith({
    DateTime? askedAt,
    DateTime? lookedAt,
    Release? Function()? newest,
    String? saidVersion,
    DateTime? saidAt,
    String? hopelessVersion,
    VersionWish? Function()? wish,
  }) => VersionNotes(
    askedAt: askedAt ?? this.askedAt,
    lookedAt: lookedAt ?? this.lookedAt,
    newest: newest == null ? this.newest : newest(),
    saidVersion: saidVersion ?? this.saidVersion,
    saidAt: saidAt ?? this.saidAt,
    hopelessVersion: hopelessVersion ?? this.hopelessVersion,
    wish: wish == null ? this.wish : wish(),
  );

  Object toJson() => {
    'askedAt': ?askedAt?.toUtc().toIso8601String(),
    'lookedAt': ?lookedAt?.toUtc().toIso8601String(),
    'newest': ?newest?.toJson(),
    'saidVersion': ?saidVersion,
    'saidAt': ?saidAt?.toUtc().toIso8601String(),
    'hopelessVersion': ?hopelessVersion,
    'wish': ?wish?.toJson(),
  };
}

DateTime? _readTime(Object? json) => json is String ? DateTime.tryParse(json) : null;

String? _readText(Object? json) => json is String ? json : null;
