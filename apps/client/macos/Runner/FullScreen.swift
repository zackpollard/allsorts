import Cocoa
import FlutterMacOS

/// The window in a space of its own, as with its green button. `lib/platform/shared/window_full_screen.dart` asks for it,
/// and hears of it too when someone did it with the button or the menu.
final class FullScreen: NSObject, NSWindowDelegate {
  private let window: NSWindow
  private let channel: FlutterMethodChannel
  /// The way there and back takes a moment, in which the system hears nothing else.
  private var isOnTheWay = false
  private var wanted: Bool?

  init(_ messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    channel = FlutterMethodChannel(name: "client/full_screen", binaryMessenger: messenger)
    super.init()
    window.delegate = self
    channel.setMethodCallHandler { [unowned self] call, result in
      wanted = call.arguments as? Bool
      go()
      result(nil)
    }
  }

  private func go() {
    guard !isOnTheWay, let isOn = wanted else { return }

    wanted = nil
    if isOn != window.styleMask.contains(.fullScreen) {
      window.toggleFullScreen(nil)
    }
  }

  private func leave(to isOn: Bool) {
    isOnTheWay = true
    channel.invokeMethod("isOn", arguments: isOn)
  }

  /// While it says that it is there, the system does not turn back.
  private func arrive() {
    DispatchQueue.main.async { [self] in
      isOnTheWay = false
      go()
    }
  }

  func windowWillEnterFullScreen(_ notification: Notification) { leave(to: true) }

  func windowDidEnterFullScreen(_ notification: Notification) { arrive() }

  func windowWillExitFullScreen(_ notification: Notification) { leave(to: false) }

  func windowDidExitFullScreen(_ notification: Notification) { arrive() }

  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    channel.invokeMethod("isOn", arguments: false)
    arrive()
  }

  func windowDidFailToExitFullScreen(_ window: NSWindow) {
    channel.invokeMethod("isOn", arguments: true)
    arrive()
  }
}
