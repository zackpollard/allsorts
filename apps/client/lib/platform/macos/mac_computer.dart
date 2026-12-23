import '../shared/computer.dart';

/// What only a Mac is asked, by `macos/Runner/Device.swift`.
class MacComputer extends Computer {
  MacComputer(super.logger) {
    Computer.channel.setMethodCallHandler((call) async => hasWindow = call.arguments as bool);
  }

  /// The app goes on when someone closes its window, and has it again after a click in the Dock.
  bool hasWindow = true;

  /// The one that its owner gave it, as in "Anna's MacBook Air". Networks give it others.
  Future<String> findName() async => await Computer.channel.invokeMethod<String>('name') ?? 'Mac';

  Future<void> closeWindow() => Computer.channel.invokeMethod('close');
}
