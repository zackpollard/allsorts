import Cocoa
import FlutterMacOS

/// The same as `Palette.background`, so that nobody sees an empty window before the first picture.
private let background = NSColor(srgbRed: 0x0A / 255, green: 0x0D / 255, blue: 0x13 / 255, alpha: 1)
private let usualWidth: CGFloat = 1280
private let smallestSize = NSSize(width: 640, height: 360)

final class MainWindow: NSWindow {
  private let flutter = FlutterViewController()
  private let video: VideoView
  private var device: Device!
  private var parts: [AnyObject] = []
  /// Those for other scripts would show a password in a window of their own, and make other letters of it.
  var allowsInputMethods = true {
    didSet { limitInput(of: firstResponder) }
  }

  init() {
    video = VideoView(flutter.engine.binaryMessenger)
    super.init(
      contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as! String
    title = name
    // The bar with the three buttons belongs to the page below it.
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    appearance = NSAppearance(named: .darkAqua)
    backgroundColor = background
    // The window has the colour of the app itself, because the video is seen through this.
    flutter.backgroundColor = .clear
    // Closed, it only waits for the next click in the Dock.
    isReleasedWhenClosed = false
    isRestorable = false
    tabbingMode = .disallowed

    let messenger = flutter.engine.binaryMessenger
    contentViewController = stack(video, below: flutter)
    initialFirstResponder = flutter.view
    contentMinSize = smallestSize
    place()

    RegisterGeneratedPlugins(registry: flutter)
    device = Device(messenger, window: self)
    parts = [
      FullScreen(messenger, window: self), MenuBar(messenger, window: self), SleepWatch(messenger),
      MediaControls(messenger),
    ]
  }

  private func stack(_ video: NSView, below app: NSViewController) -> NSViewController {
    let both = NSViewController()
    both.view = NSView()
    both.addChild(app)
    for view in [video, app.view] {
      view.frame = both.view.bounds
      view.autoresizingMask = [.width, .height]
      both.view.addSubview(view)
    }
    return both
  }

  /// Where it was, or else in a size that fits the largest screen. The system keeps it on a screen that is there.
  private func place() {
    let room = NSScreen.screens.map(\.visibleFrame).max { $0.width < $1.width } ?? .zero
    let width = min(max(room.width * 2 / 3, usualWidth), room.width)
    let height = min(width * 9 / 16, contentRect(forFrameRect: room).height)
    let size = frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: height)).size
    setFrame(
      NSRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height),
      display: false)
    setFrameAutosaveName("main")
  }

  func bringBack() {
    if isMiniaturized {
      deminiaturize(nil)
    }
    makeKeyAndOrderFront(nil)
    device.hasWindow = true
  }

  /// The field of Flutter gets the keys before or after the app has said what is typed there.
  override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
    limitInput(of: responder)
    return super.makeFirstResponder(responder)
  }

  private func limitInput(of responder: NSResponder?) {
    guard let field = responder as? NSTextView else { return }

    field.inputContext?.allowedInputSourceLocales =
      allowsInputMethods ? nil : [NSAllRomanInputSourcesLocaleIdentifier]
  }

  /// The app hears of it before it goes out of sight.
  override func close() {
    device.hasWindow = false
    super.close()
  }

  /// Has the app do what is left to do before it ends.
  func askToLeave(then finish: @escaping () -> Void) {
    FlutterMethodChannel(
      name: "flutter/platform", binaryMessenger: flutter.engine.binaryMessenger,
      codec: FlutterJSONMethodCodec.sharedInstance()
    ).invokeMethod("System.requestAppExit", arguments: nil) { [video] _ in
      video.letGo()
      finish()
    }
  }
}
