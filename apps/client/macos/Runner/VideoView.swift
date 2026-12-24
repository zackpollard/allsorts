import Cocoa
import FlutterMacOS

/// How bright the light in a video is where it does not say so itself, in nits. HLG has no other.
private let usualBrightness: Float = 1000
private let darkest: Float = 0.005
/// What a layer in PQ shows for its highest value.
private let brightestInPq: Float = 10_000

/// The video, below the app, which leaves a hole for it. A picture within the app's own could not be in HDR. Asked by
/// `lib/platform/macos/video_layer.dart`.
final class VideoView: NSView {
  private let picture = CAMetalLayer()
  private let drawer: VideoDrawer
  private let channel: FlutterMethodChannel
  /// Of the video. Null until there is one.
  private var pictureSize: CGSize?
  private var shape = "fit"
  /// Where the app has room for it, from the top left of the window. Null while that is all of it.
  private var part: CGRect?
  private var wasHdr = false
  /// Whether the picture is drawn for light that is brighter than white.
  private var isBright = false

  init(_ messenger: FlutterBinaryMessenger) {
    drawer = VideoDrawer(layer: picture)
    channel = FlutterMethodChannel(name: "client/video", binaryMessenger: messenger)
    super.init(frame: .zero)
    let black = CALayer()
    black.backgroundColor = .black
    black.masksToBounds = true
    black.addSublayer(picture)
    layer = black
    wantsLayer = true
    adapt(brightest: nil)
    channel.setMethodCallHandler { [unowned self] call, result in answer(call, result) }
  }

  required init?(coder: NSCoder) { nil }

  private func answer(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch (call.method, call.arguments) {
    case ("attach", let player as Int64):
      drawer.attach(player) { problem in
        result(problem.map { FlutterError(code: "failed", message: $0, details: nil) })
      }
    case ("adapt", let brightest):
      adapt(brightest: brightest as? Double)
      drawer.drawAgain { result(nil) }
    case ("place", let place as [Any]):
      pictureSize = CGSize(width: place[0] as! Double, height: place[1] as! Double)
      shape = place[2] as! String
      let sides = place.dropFirst(3).map { $0 as! Double }
      part = sides.isEmpty ? nil : CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
      picture.wantsExtendedDynamicRangeContent = isBright
      self.place()
      result(nil)
    case ("clear", _):
      pictureSize = nil
      // Otherwise the screen would keep the power up that it needs for this.
      picture.wantsExtendedDynamicRangeContent = false
      drawer.clear()
      result(nil)
    case ("isHdr", _):
      result(wasHdr)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func letGo() { drawer.letGo() }

  /// For a video in HDR whose light is as bright as this, or for one in ordinary colours. The system makes less of the
  /// light where the screen does not get as bright.
  private func adapt(brightest: Double?) {
    let light = brightest.map { $0 > 0 ? Float($0) : usualBrightness }
    isBright = light != nil
    picture.wantsExtendedDynamicRangeContent = isBright && pictureSize != nil
    picture.colorspace = CGColorSpace(name: isBright ? CGColorSpace.itur_2100_PQ : CGColorSpace.sRGB)
    picture.edrMetadata = light.map {
      .hdr10(minLuminance: darkest, maxLuminance: $0, opticalOutputScale: brightestInPq)
    }
  }

  override func layout() {
    super.layout()
    place()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    place()
  }

  private func place() {
    let scale = window?.backingScaleFactor ?? 1
    // Layers count from below.
    let room = part.map { CGRect(x: $0.minX, y: bounds.height - $0.maxY, width: $0.width, height: $0.height) } ?? bounds
    let area = findPictureArea(pictureSize, in: room.size, at: room.origin, shape: shape, scale: scale)
    picture.frame = area.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    drawer.size = area.size
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let center = NotificationCenter.default
    for (name, sender) in [
      (NSWindow.didChangeScreenNotification, window), (NSWindow.didChangeOcclusionStateNotification, window),
      (NSApplication.didChangeScreenParametersNotification, nil),
    ] {
      center.addObserver(self, selector: #selector(look), name: name, object: sender)
    }
    look()
  }

  /// Which screen this is on, and whether anybody can see it.
  @objc private func look() {
    drawer.isSeen = window?.occlusionState.contains(.visible) ?? false
    drawer.beat = window?.screen?.displayUpdateGranularity ?? 0
    let isHdr = findHdr()
    if isHdr != wasHdr {
      wasHdr = isHdr
      channel.invokeMethod("isHdr", arguments: isHdr)
    }
  }

  /// Whether the screen can get brighter than white. A window that is out of sight has none, and comes back to the last.
  private func findHdr() -> Bool {
    window?.screen.map { $0.maximumPotentialExtendedDynamicRangeColorComponentValue > 1 } ?? wasHdr
  }
}
