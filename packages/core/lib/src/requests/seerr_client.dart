import 'package:jellyfin_api/jellyfin_api.dart';

import 'outside_item.dart';

/// Every no, from looking for the service to asking for a title.
enum Refusal {
  // Looking for it. Those that say more come later.
  invalidAddress,
  unreachable,
  notSeerr,
  otherKind,
  notSetUp,

  // Signing in. The first two leave the password.
  quickConnectOff,
  quickConnectUnknown,
  otherServer,
  noJellyfin,
  noAccount,
  wrongPassword,
  signInOff,
  signInFailed,
  needsRestart,

  // Asking and deciding.
  signedOut,
  notAllowed,

  /// Signed out or not allowed: the service says the same for both.
  unclear,
  limitUsed,
  blocked,
  taken,
  nothingLeft,
  tooLate,
  decided,
  gone,
  noDetails,
  silent,
}

class SeerrRefused implements Exception {
  const SeerrRefused(this.reason);

  final Refusal reason;

  @override
  String toString() => 'Refused: ${reason.name}';
}

/// The service for requests cannot be reached, or something in front of it answers instead. That says nothing about the
/// server.
class SeerrUnreachable extends ServerUnreachable {
  const SeerrUnreachable(super.reason);
}

/// What the service says about itself to anyone.
class SeerrFacts {
  const SeerrFacts({
    required this.baseUrl,
    required this.name,
    this.hasFilms4k = false,
    this.hasSeries4k = false,
    this.takesSingleSeasons = true,
    this.hasSpecials = false,
    this.hidesThere = false,
    this.hidesRequested = false,
    this.hasPictures = false,
  });

  final Uri baseUrl;

  /// As its owner called it.
  final String name;
  final bool hasFilms4k;
  final bool hasSeries4k;
  final bool takesSingleSeasons;
  final bool hasSpecials;

  /// What the rows should leave out.
  final bool hidesThere;
  final bool hidesRequested;

  /// Whether it hands on pictures the way it is meant to.
  final bool hasPictures;
}

/// Its rights, by their bits. Whoever has [admin] has all of them.
abstract final class _Right {
  static const admin = 2;
  static const manageRequests = 16;
  static const request = 32;
  static const approve = 128;
  static const approveFilms = 256;
  static const approveSeries = 512;
  static const request4k = 1024;
  static const requestFilms4k = 2048;
  static const requestSeries4k = 4096;
  static const viewRequests = 16384;
  static const approve4k = 32768;
  static const approveFilms4k = 65536;
  static const approveSeries4k = 131072;
  static const requestFilms = 262144;
  static const requestSeries = 524288;
}

/// Someone there, and what they may do.
class SeerrPerson {
  const SeerrPerson({required this.id, required this.serverUserId, required this.permissions});

  final int id;

  /// Who they are on the Jellyfin server.
  final String? serverUserId;
  final int permissions;

  bool canAsk(OutsideKind kind, {bool is4k = false}) => switch (kind) {
    OutsideKind.film when is4k => _has(_Right.request4k | _Right.requestFilms4k),
    OutsideKind.film => _has(_Right.request | _Right.requestFilms),
    OutsideKind.series when is4k => _has(_Right.request4k | _Right.requestSeries4k),
    OutsideKind.series => _has(_Right.request | _Right.requestSeries),
    _ => false,
  };

  bool isApprovedAtOnce(OutsideKind kind, {bool is4k = false}) {
    final isFilm = kind == OutsideKind.film;
    final byKind = switch (is4k) {
      true => _Right.approve4k | (isFilm ? _Right.approveFilms4k : _Right.approveSeries4k),
      false => _Right.approve | (isFilm ? _Right.approveFilms : _Right.approveSeries),
    };
    return _has(_Right.manageRequests | byKind);
  }

  bool get canDecide => _has(_Right.manageRequests);

  bool get canSeeOthers => _has(_Right.manageRequests | _Right.viewRequests);

  /// Whether they have one of these [rights].
  bool _has(int rights) => permissions & (rights | _Right.admin) != 0;
}
