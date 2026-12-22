import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

typedef _OpenStream = ({JellyfinClient client, Future<void> isBack});

/// What servers keep open for this app, such as the tuner of a channel, or are still busy opening. Everyone who uses
/// the app shares it, because the tuner that the last person left may be the only one the server has.
class OpenStreams {
  final _open = <_OpenStream>{};

  /// Without those that take so long that nobody should wait for them any more.
  final _awaited = <_OpenStream>{};

  /// [end] completes when the server has it back, or has failed to open it. Nobody waits for it any longer than for
  /// [awaited].
  void add(JellyfinClient client, Future<void> end, {Future<void>? awaited}) {
    _keep(_open, client, end);
    _keep(_awaited, client, awaited ?? end);
  }

  void _keep(Set<_OpenStream> streams, JellyfinClient client, Future<void> end) {
    final stream = (client: client, isBack: end.then<void>((_) {}, onError: (_) {}));
    streams.add(stream);
    unawaited(stream.isBack.whenComplete(() => streams.remove(stream)));
  }

  /// What may come back soon on a server, for whoever wants something opened there.
  Set<Future<void>> awaitedOn(Uri server) => {
    for (final (:client, :isBack) in _awaited)
      if (client.baseUrl == server) isBack,
  };

  /// Completes when a sign-in has nothing left to give back. Without it the server would not take anything back.
  Future<void> whenReturned(String? token) => Future.wait([
    for (final (:client, :isBack) in _open)
      if (client.token == token) isBack,
  ]);
}
