import 'package:jellyfin_api/jellyfin_api.dart';

import '../playback/playback.dart';

enum RemotePlayerProblem {
  /// The person signed in there may not play it, or may not be controlled from here.
  notAllowed,

  /// The device is no longer connected to the server.
  gone,
  failed,
}

/// A device was not told what it was meant to do.
class RemoteLinkFailed implements Exception {
  const RemoteLinkFailed(this.problem, this.reason);

  final RemotePlayerProblem problem;

  /// For the log.
  final String reason;

  @override
  String toString() => reason;
}

/// The way to the player of another device.
///
/// Whatever is asked for here is done as soon as the device was told, which is not to say that it does it. Throws a
/// [RemoteLinkFailed] when it was not told.
abstract interface class RemoteLink {
  /// From now on [onTold] hears how the device is, each time that something is said about it, and [onProblem] what goes
  /// wrong there by itself.
  void follow({
    required void Function(SessionInfoDto session) onTold,
    required void Function(RemotePlayerProblem problem) onProblem,
  });

  /// Lets go of the device, whether or not it was followed.
  void close();

  /// In place of everything that is there, beginning with the one at [start].
  Future<void> play(List<BaseItemDto> items, {required int start, required Duration from, required TrackChoice tracks});

  /// Puts more into the queue there, after the current one or at its end.
  Future<void> add(List<BaseItemDto> items, {required bool isNext});

  Future<void> control(PlaystateCommand command);

  Future<void> seekTo(Duration position);

  Future<void> obey(GeneralCommandType command, Map<String, Object> arguments);
}
