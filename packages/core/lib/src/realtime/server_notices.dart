import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import 'server_events.dart';

enum ServerNoticeKind {
  stopping,
  restarting,

  /// The server answers again after it said it would stop.
  back,

  // The rest is for administrators.
  restartNeeded,
  pluginInstalling,
  pluginInstalled,
  pluginFailed,
  pluginCancelled,
  pluginRemoved,
}

class ServerNotice {
  const ServerNotice(this.kind, {this.name = ''});

  final ServerNoticeKind kind;

  /// Of the plugin it is about.
  final String name;
}

/// What the server says about itself and about this person's account.
class ServerNotices {
  ServerNotices({required ServerEvents events, required Profile profile, required void Function() onDeleted})
    : _events = events,
      _profile = profile,
      _onDeleted = onDeleted;

  static const _kinds = {
    SessionMessageType.serverShuttingDown: ServerNoticeKind.stopping,
    SessionMessageType.serverRestarting: ServerNoticeKind.restarting,
    SessionMessageType.restartRequired: ServerNoticeKind.restartNeeded,
    SessionMessageType.packageInstalling: ServerNoticeKind.pluginInstalling,
    SessionMessageType.packageInstallationCompleted: ServerNoticeKind.pluginInstalled,
    SessionMessageType.packageInstallationFailed: ServerNoticeKind.pluginFailed,
    SessionMessageType.packageInstallationCancelled: ServerNoticeKind.pluginCancelled,
    SessionMessageType.packageUninstalled: ServerNoticeKind.pluginRemoved,
  };
  static const _forEveryone = {ServerNoticeKind.stopping, ServerNoticeKind.restarting};

  final ServerEvents _events;
  final Profile _profile;

  /// This person no longer exists on the server.
  final void Function() _onDeleted;
  final _all = StreamController<ServerNotice>.broadcast(sync: true);
  late final StreamSubscription<ServerEvent> _subscription;
  late final List<void Function()> _stops;

  /// Whether the server said it would go, and has not come back yet.
  bool _isExpected = false;

  Stream<ServerNotice> get all => _all.stream;

  void start() {
    _subscription = _events.all.listen(_onEvent);
    _stops = [
      _events.gaps.listen((_) => unawaited(_profile.reload())),
      _events.isConnected.listen((isConnected) => isConnected ? _onConnected() : null),
    ];
  }

  void stop() {
    unawaited(_subscription.cancel());
    for (final stop in _stops) {
      stop();
    }
  }

  void _onConnected() {
    if (_isExpected) {
      _isExpected = false;
      _all.add(const ServerNotice(ServerNoticeKind.back));
    }
  }

  void _onEvent(ServerEvent event) {
    if (event.type == SessionMessageType.userUpdated) {
      unawaited(_profile.reload());
    }
    if (event.type == SessionMessageType.userDeleted) {
      _onDeleted();
    }

    final kind = _kinds[event.type];
    if (kind == null || !_forEveryone.contains(kind) && !(_profile.policy?.isAdministrator ?? false)) {
      return;
    }

    // A restart is announced as such first, and then as stopping like any other.
    final isRepeated = _isExpected && _forEveryone.contains(kind);
    _isExpected = _isExpected || _forEveryone.contains(kind);
    if (!isRepeated) {
      _all.add(ServerNotice(kind, name: '${event.fields['Name'] ?? ''}'));
    }
  }
}
