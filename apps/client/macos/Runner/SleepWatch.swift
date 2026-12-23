import Cocoa
import FlutterMacOS

/// The Mac itself would wait for half a minute. Whoever closes it wants to go.
private let longestWait = 3.0

/// Tells `lib/platform/shared/computer_sleep.dart` when the Mac is about to sleep, and when someone woke it.
final class SleepWatch {
  private let channel: FlutterMethodChannel

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "client/sleep", binaryMessenger: messenger)
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [unowned self] _ in
      announce()
    }
    center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [unowned self] _ in
      channel.invokeMethod("wake", arguments: nil)
    }
  }

  /// The Mac sleeps once this has returned.
  private func announce() {
    var isAnswered = false
    channel.invokeMethod("sleep", arguments: nil) { _ in isAnswered = true }
    let end = Date(timeIntervalSinceNow: longestWait)
    while !isAnswered && Date() < end {
      RunLoop.current.run(mode: .default, before: end)
    }
  }
}
