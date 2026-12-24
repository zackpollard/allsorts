import 'package:core/core.dart';

import '../shared/computer.dart';

/// What only a Mac is asked, by `macos/Runner/Device.swift`.
class MacComputer extends Computer {
  MacComputer(super.logger) {
    Computer.channel.setMethodCallHandler((call) async => hasWindow.value = call.arguments as bool);
  }

  /// The app goes on when someone closes its window, and has it again after a click in the Dock.
  final hasWindow = Observable(true);

  /// The one that its owner gave it, as in "Anna's MacBook Air". Networks give it others.
  Future<String> findName() async => await Computer.channel.invokeMethod<String>('name') ?? 'Mac';

  /// Shows which apps may look around at home, for its owner to change.
  Future<void> openSettings() => Computer.channel.invokeMethod('openSettings');
}
