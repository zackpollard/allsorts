import Cocoa
import FlutterMacOS

/// The menus at the top of the screen. `lib/platform/macos/mac_menus.dart` says what they are called, and what of that which
/// the app does itself makes sense right now. The rest is up to the system, which also knows when it can be done.
final class MenuBar: NSObject, NSMenuItemValidation, NSMenuDelegate {
  private let window: MainWindow
  private let channel: FlutterMethodChannel
  private var texts: [String: String] = [:]
  private var offered: Set<String> = []
  private var fullScreen: NSMenuItem?

  /// These lead somewhere, so they bring the window back. The others are about what is in it.
  private static let places: Set<String> = ["settings", "search"]

  init(_ messenger: FlutterBinaryMessenger, window: MainWindow) {
    self.window = window
    channel = FlutterMethodChannel(name: "client/menus", binaryMessenger: messenger)
    super.init()
    NSWindow.allowsAutomaticWindowTabbing = false
    channel.setMethodCallHandler { [unowned self] call, result in
      switch (call.method, call.arguments) {
      case ("show", let texts as [String: String]):
        self.texts = texts
        build()
        result(nil)
      case ("offer", let choices as [String]):
        offered = Set(choices)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Until the app has read its texts, or when it cannot. It can always be left.
  static func showFirst() {
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as! String
    let app = NSMenu()
    app.addItem(withTitle: "Quit \(name)", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    show([app])
  }

  private static func show(_ menus: [NSMenu]) {
    let bar = NSMenu()
    for menu in menus {
      bar.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
    }
    NSApp.mainMenu = bar
  }

  private func build() {
    let app = menu("app", [
      item("about", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
      .separator(),
      choice("settings", ","),
      .separator(),
      item("hide", #selector(NSApplication.hide), "h"),
      item("hideOthers", #selector(NSApplication.hideOtherApplications), "h", [.command, .option]),
      item("showAll", #selector(NSApplication.unhideAllApplications)),
      .separator(),
      item("quit", #selector(NSApplication.terminate), "q"),
    ])
    let file = menu("file", [item("close", #selector(NSWindow.performClose), "w")])
    let edit = menu("edit", [
      choice("undo", "z"),
      choice("redo", "Z"),
      .separator(),
      choice("cut", "x"),
      choice("copy", "c"),
      choice("paste", "v"),
      choice("selectAll", "a"),
      .separator(),
      choice("search", "f"),
    ])
    let fullScreen = item("fullScreen", #selector(NSWindow.toggleFullScreen), "f", [.command, .control])
    let view = menu("view", [
      choice("zoomReset", "0"),
      choice("zoomIn", "+"),
      choice("zoomOut", "-"),
      .separator(),
      fullScreen,
    ])
    view.delegate = self
    self.fullScreen = fullScreen
    let windows = menu("window", [
      item("minimize", #selector(NSWindow.performMiniaturize), "m"),
      item("fill", #selector(NSWindow.performZoom)),
      .separator(),
      item("toFront", #selector(NSApplication.arrangeInFront)),
    ])
    Self.show([app, file, edit, view, windows])
    NSApp.windowsMenu = windows
  }

  private func menu(_ name: String, _ items: [NSMenuItem]) -> NSMenu {
    let menu = NSMenu(title: texts[name] ?? "")
    menu.items = items
    return menu
  }

  private func item(
    _ name: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command
  ) -> NSMenuItem {
    let item = NSMenuItem(title: texts[name] ?? "", action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.identifier = NSUserInterfaceItemIdentifier(name)
    return item
  }

  /// Something that the app does.
  private func choice(_ name: String, _ key: String) -> NSMenuItem {
    let choice = item(name, #selector(choose), key)
    choice.target = self
    return choice
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    let name = item.identifier!.rawValue
    return offered.contains(name) && (window.isVisible || Self.places.contains(name))
  }

  @objc private func choose(_ item: NSMenuItem) {
    let name = item.identifier!.rawValue
    if Self.places.contains(name) {
      window.bringBack()
    }
    channel.invokeMethod("chosen", arguments: name)
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    fullScreen?.title = texts[window.styleMask.contains(.fullScreen) ? "fullScreenEnd" : "fullScreen"] ?? ""
  }
}
