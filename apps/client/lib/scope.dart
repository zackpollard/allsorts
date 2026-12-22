import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'platform/platform.dart';

/// What the whole app shares, whoever is signed in.
class Services {
  Services({required this.platform, required this.logger, required this.transport, required this.createClient})
    : accounts = AccountStore(platform.store),
      preferences = Preferences(platform.store);

  final ClientPlatform platform;
  final Logger logger;
  final ApiTransport transport;
  final ClientFactory createClient;
  final AccountStore accounts;
  final Preferences preferences;

  /// Forgets a sign-in the server has ended. Late answers to an older one are ignored.
  Future<void> signOutRevoked(String token) async {
    final account = accounts.all.where((account) => account.token == token).firstOrNull;
    if (account != null) {
      await accounts.remove(account);
    }
  }
}

/// What belongs to the person signed in.
class Session {
  Session({required this.account, required this.client, required Services services})
    : _services = services,
      library = Library(client: client, logger: services.logger);

  final Account account;
  final JellyfinClient client;
  final Library library;
  final Services _services;

  Playback newPlayback() => Playback(
    client: client,
    player: _services.platform.player,
    planner: PlaybackPlanner(client: client, capabilities: _services.platform.capabilities),
    reporter: PlaybackReporter(client: client, logger: _services.logger, onStopped: library.markChanged),
    logger: _services.logger,
  );
}

class ServicesScope extends InheritedWidget {
  const ServicesScope({super.key, required this.services, required super.child});

  final Services services;

  static Services of(BuildContext context) => context.getInheritedWidgetOfExactType<ServicesScope>()!.services;

  @override
  bool updateShouldNotify(ServicesScope old) => false;
}

class SessionScope extends InheritedWidget {
  const SessionScope({super.key, required this.session, required super.child});

  final Session session;

  static Session of(BuildContext context) => context.getInheritedWidgetOfExactType<SessionScope>()!.session;

  @override
  bool updateShouldNotify(SessionScope old) => false;
}
