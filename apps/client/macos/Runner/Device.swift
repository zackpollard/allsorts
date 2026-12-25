import Cocoa
import FlutterMacOS
import SystemConfiguration

private let homeSettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork"

/// What `lib/platform/shared/computer.dart` and `lib/platform/macos/mac_computer.dart` ask of the Mac.
final class Device {
  private let window: MainWindow
  private let channel: FlutterMethodChannel
  /// While this is here, the screen stays on.
  private var watching: NSObjectProtocol?
  /// Whether it is there at all, also where nobody can see it.
  var hasWindow = true {
    didSet { channel.invokeMethod("hasWindow", arguments: hasWindow) }
  }

  init(_ messenger: FlutterBinaryMessenger, window: MainWindow) {
    self.window = window
    channel = FlutterMethodChannel(name: "client/device", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] call, result in result(answer(call)) }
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
    case ("openSettings", _):
      NSWorkspace.shared.open(URL(string: homeSettings)!)
      return nil
    case ("allowInputMethods", let isOn as Bool):
      window.allowsInputMethods = isOn
      return nil
    case ("showIcon", let name as String):
      showIcon(name)
      return nil
    case ("close", _):
      // As with Cmd+Q, once this has its answer.
      NSApp.perform(#selector(NSApplication.terminate), with: nil, afterDelay: 0)
      return nil
    default:
      return FlutterMethodNotImplemented
    }
  }

  private func findFolder(_ kind: FileManager.SearchPathDirectory) -> String {
    FileManager.default.urls(for: kind, in: .userDomainMask)[0]
      .appendingPathComponent(Bundle.main.bundleIdentifier!).path
  }

  /// The Dock goes back to the icon in the bundle when the app ends. That one is part of what is signed, so it stays. It has
  /// no file here, and nil brings it back.
  private func showIcon(_ name: String) {
    NSApp.applicationIconImage = Bundle.main.url(forResource: name, withExtension: "svg").flatMap(NSImage.init(contentsOf:))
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
