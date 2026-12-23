import Cocoa
import FlutterMacOS
import SystemConfiguration

/// What `lib/platform/shared/computer.dart` and `lib/platform/macos/mac_computer.dart` ask of the Mac.
final class Device {
  private let window: NSWindow
  /// While this is here, the screen stays on.
  private var watching: NSObjectProtocol?

  init(_ messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    let channel = FlutterMethodChannel(name: "client/device", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] call, result in result(answer(call)) }
    let center = NotificationCenter.default
    center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in
      channel.invokeMethod("hasWindow", arguments: false)
    }
    center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: nil) { _ in
      if window.occlusionState.contains(.visible) {
        channel.invokeMethod("hasWindow", arguments: true)
      }
    }
  }

  private func answer(_ call: FlutterMethodCall) -> Any? {
    switch (call.method, call.arguments) {
    case ("name", _):
      return SCDynamicStoreCopyComputerName(nil, nil) as String?
    case ("folders", _):
      return ["data": findFolder(.applicationSupportDirectory), "cache": findFolder(.cachesDirectory)]
    case ("keepScreenOn", let isOn as Bool):
      keepScreenOn(isOn)
      return nil
    case ("open", let page as String):
      let isOpen = URL(string: page).map(NSWorkspace.shared.open) ?? false
      return isOpen ? nil : FlutterError(code: "failed", message: "Nothing here opens it", details: nil)
    case ("close", _):
      window.close()
      return nil
    default:
      return FlutterMethodNotImplemented
    }
  }

  private func findFolder(_ kind: FileManager.SearchPathDirectory) -> String {
    FileManager.default.urls(for: kind, in: .userDomainMask)[0]
      .appendingPathComponent(Bundle.main.bundleIdentifier!).path
  }

  private func keepScreenOn(_ isOn: Bool) {
    if let activity = watching {
      ProcessInfo.processInfo.endActivity(activity)
    }
    watching = isOn
      ? ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .idleDisplaySleepDisabled], reason: "A video is playing")
      : nil
  }
}
