import 'dart:io';

import '../shared/computer.dart';

/// What an iPhone or iPad says about itself.
class IosFacts {
  IosFacts.of(Map<String, Object?> description)
    : kind = description['kind']! as String,
      system = description['system']! as String,
      memory = description['memory']! as int,
      data = description['data']! as String,
      cache = description['cache']! as String,
      isComingBack = description['isComingBack']! as bool;

  /// iOS keeps the name that its owner gave it to itself.
  final String kind;

  /// Such as "iPadOS 26.5".
  final String system;

  /// In bytes, for all apps together.
  final int memory;

  /// Folders that no other app gets into. The first one stays on this device, see `Folders.swift`. The second one may be
  /// emptied by the system whenever it needs the room.
  final String data;
  final String cache;

  /// Whether the system ended the app behind the back of whoever opens it now.
  final bool isComingBack;
}

/// What only an iPhone or iPad is asked, by `ios/Runner/Device.swift`.
class IosDevice extends Computer {
  const IosDevice(super.logger);

  Future<IosFacts> describe() async =>
      IosFacts.of((await Computer.channel.invokeMapMethod<String, Object?>('describe'))!);

  /// Whether iOS keeps this app from a [neighbour] at home, because its owner has said no.
  Future<bool> isKeptFrom(InternetAddress neighbour) async =>
      (await Computer.channel.invokeMethod<bool>('isKeptFrom', neighbour.address))!;

  /// Shows what this app may do, for its owner to change.
  Future<void> openSettings() => Computer.channel.invokeMethod('openSettings');
}
