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
  /// Since the window was opened, nobody has been in it. So it may still have to fill the screen as it did before.
  private var isNew = true
  /// Whether the window fills the screen when it is opened again, also after the app has ended.
  private var isKept: Bool {
    get { UserDefaults.standard.bool(forKey: "isFullScreen") }
    set { UserDefaults.standard.set(newValue, forKey: "isFullScreen") }
  }

  init(_ messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    channel = FlutterMethodChannel(name: "client/full_screen", binaryMessenger: messenger)
    super.init()
    window.delegate = self
    channel.setMethodCallHandler { [unowned self] call, result in
      let isOn = call.arguments as! Bool
      wanted = isOn
      // Also without a window: a video that ends takes away the full screen that it brought.
      isKept = isOn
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
    // A window that is closed gives up its space as well, but nobody asked for that.
    if window.isVisible {
      isKept = isOn
    }
    channel.invokeMethod("isOn", arguments: isOn)
  }

  /// While it says that it is there, the system does not turn back.
  private func arrive() {
    DispatchQueue.main.async { [self] in
      isOnTheWay = false
      go()
    }
  }

  /// Not before the window has the keys, because a space of its own takes the screen from whatever someone does.
  func windowDidBecomeKey(_ notification: Notification) {
    guard isNew else { return }

    isNew = false
    if isKept {
      wanted = true
      go()
    }
  }

  func windowWillClose(_ notification: Notification) { isNew = true }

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
