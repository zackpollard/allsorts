import AVFoundation
import Flutter
import UIKit

/// Reads codes with the camera, which is only on between "open" and "close". Its pictures go to the screen and are looked through
/// for a code, and then they are gone. The names are those of `lib/platform/shared/host_code_reader.dart`.
final class CodeReader {
  static var hasCamera: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

  private let channel: FlutterMethodChannel
  private let textures: FlutterTextureRegistry
  private let findScene: () -> UIWindowScene?
  private var sight: CameraSight?
  private var turns: NSObjectProtocol?

  init(_ messenger: FlutterBinaryMessenger, textures: FlutterTextureRegistry, findScene: @escaping () -> UIWindowScene?) {
    channel = FlutterMethodChannel(name: "client/codes", binaryMessenger: messenger)
    self.textures = textures
    self.findScene = findScene
    channel.setMethodCallHandler { [unowned self] call, result in
      switch call.method {
      case "isAllowed":
        result(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
      case "ask":
        ask(result)
      case "openSettings":
        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) { _ in result(nil) }
      case "open":
        open(result)
      case "close":
        close()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit { close() }

  /// iOS asks once. From then on only its settings change anything, and it ends the app when somebody does so there.
  private func ask(_ result: @escaping FlutterResult) {
    AVCaptureDevice.requestAccess(for: .video) { isAllowed in
      DispatchQueue.main.async { result(isAllowed ? "yes" : "never") }
    }
  }

  private func open(_ result: @escaping FlutterResult) {
    close()
    let sight = CameraSight(
      textures, onCode: { [weak self] in self?.channel.invokeMethod("code", arguments: $0) },
      onEnd: { [weak self] in
        self?.close()
        self?.channel.invokeMethod("end", arguments: nil)
      })
    self.sight = sight
    // The page is turned a moment after the device.
    turns = NotificationCenter.default.addObserver(forName: Self.turned, object: nil, queue: .main) { [weak self] _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.tellQuarters() }
    }
    UIDevice.current.beginGeneratingDeviceOrientationNotifications()
    sight.open { [weak self] size in
      guard let self, let size else {
        // Else iOS has it go on as soon as it may, and it would look for codes behind the words that it does not start.
        if let self, self.sight === sight {
          close()
        }
        return result(FlutterError(code: "camera", message: "The camera does not start", details: nil))
      }

      result(["picture": sight.id, "width": Int(size.width), "height": Int(size.height), "quarters": findQuarters()])
    }
  }

  private static let turned = UIDevice.orientationDidChangeNotification

  private func close() {
    guard let sight else { return }

    self.sight = nil
    sight.close()
    turns.map(NotificationCenter.default.removeObserver)
    turns = nil
    UIDevice.current.endGeneratingDeviceOrientationNotifications()
  }

  private func tellQuarters() {
    if sight != nil {
      channel.invokeMethod("turn", arguments: findQuarters())
    }
  }

  /// The camera at the back sees as a device does that has its foot on the right.
  private func findQuarters() -> Int {
    switch findScene()?.interfaceOrientation {
    case .landscapeRight: return 0
    case .landscapeLeft: return 2
    case .portraitUpsideDown: return 3
    default: return 1
    }
  }
}

/// One look through the camera. It takes its time with everything, so it is asked on a queue of its own.
private final class CameraSight: NSObject, FlutterTexture, AVCaptureVideoDataOutputSampleBufferDelegate,
  AVCaptureMetadataOutputObjectsDelegate
{
  private(set) var id: Int64 = 0
  private let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "codes", qos: .userInitiated)
  private let textures: FlutterTextureRegistry
  private let onCode: (String) -> Void
  private let onEnd: () -> Void
  private let lock = NSLock()
  private var latest: CVPixelBuffer?
  private var observers: [NSObjectProtocol] = []
  /// Gets the size of the first picture, or nil when there will be none.
  private var onOpen: ((CGSize?) -> Void)?

  init(_ textures: FlutterTextureRegistry, onCode: @escaping (String) -> Void, onEnd: @escaping () -> Void) {
    self.textures = textures
    self.onCode = onCode
    self.onEnd = onEnd
    super.init()
    id = textures.register(self)
    // Another app has it, or the device is too hot.
    for name in [Notification.Name.AVCaptureSessionWasInterrupted, .AVCaptureSessionRuntimeError] {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] _ in
          // One may still be on its way when this has been closed, and the next one is open.
          guard let self, !observers.isEmpty else { return }

          onOpen == nil ? onEnd() : tellOpen(nil)
        })
    }
  }

  func open(_ onOpen: @escaping (CGSize?) -> Void) {
    self.onOpen = onOpen
    queue.async { [self] in
      if prepare() {
        session.startRunning()
      }
      if !session.isRunning {
        DispatchQueue.main.async { self.tellOpen(nil) }
      }
    }
  }

  private func tellOpen(_ size: CGSize?) {
    let tell = onOpen
    // Whoever hears that there will be none closes this.
    onOpen = nil
    tell?(size)
  }

  private func prepare() -> Bool {
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ?? .default(for: .video)
    guard let camera, let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return false }

    session.addInput(input)
    if session.canSetSessionPreset(.hd1920x1080) {
      session.sessionPreset = .hd1920x1080
    }
    let pictures = AVCaptureVideoDataOutput()
    pictures.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    pictures.setSampleBufferDelegate(self, queue: queue)
    let codes = AVCaptureMetadataOutput()
    guard session.canAddOutput(pictures), session.canAddOutput(codes) else { return false }

    session.addOutput(pictures)
    session.addOutput(codes)
    guard codes.availableMetadataObjectTypes.contains(.qr) else { return false }

    codes.setMetadataObjectsDelegate(self, queue: .main)
    codes.metadataObjectTypes = [.qr]
    if #available(iOS 16, *), session.isMultitaskingCameraAccessSupported {
      // On an iPad that shows the app in a window.
      session.isMultitaskingCameraAccessEnabled = true
    }
    return true
  }

  func captureOutput(_: AVCaptureOutput, didOutput sample: CMSampleBuffer, from _: AVCaptureConnection) {
    guard let picture = CMSampleBufferGetImageBuffer(sample) else { return }

    lock.withLock { latest = picture }
    let size = CVImageBufferGetEncodedSize(picture)
    DispatchQueue.main.async { [self] in
      if !observers.isEmpty {
        tellOpen(size)
        textures.textureFrameAvailable(id)
      }
    }
  }

  func metadataOutput(_: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from _: AVCaptureConnection) {
    let words = objects.lazy.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
    if !observers.isEmpty, let text = words.first {
      onCode(text)
    }
  }

  /// Flutter asks on a thread of its own.
  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? { lock.withLock { latest.map(Unmanaged.passRetained) } }

  func close() {
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    tellOpen(nil)
    textures.unregisterTexture(id)
    queue.async { [session] in session.stopRunning() }
  }
}
