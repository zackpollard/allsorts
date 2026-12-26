import AVKit
import Flutter

/// The video in a small window in front of other apps, or of this one. iOS shows only the picture there and leaves the app where
/// it was. The names are those of `lib/platform/shared/host_small_window.dart`.
final class SmallWindow: NSObject, AVPictureInPictureControllerDelegate {
  static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

  /// How long iOS may take to find out whether a video that was just offered can go there.
  private static let patience = 1.0

  private let channel: FlutterMethodChannel
  private let picture: PictureView
  /// Made with the first video, so that nothing of it delays the start of the app.
  private var window: AVPictureInPictureController?
  private var isOffered = false
  private var asker: FlutterResult?
  private var possibility: NSKeyValueObservation?
  private var wasAway = false
  private var observers: [NSObjectProtocol] = []

  var onEnd: (() -> Void)?
  /// Whether it is there and goes on to be.
  private(set) var needsPicture = false
  private var isOn = false {
    didSet {
      if isOn != oldValue {
        channel.invokeMethod("change", arguments: isOn)
      }
      needsPicture = isOn
      if !isOn {
        onEnd?()
      }
    }
  }

  init(_ messenger: FlutterBinaryMessenger, picture: PictureView) {
    channel = FlutterMethodChannel(name: "client/small_window", binaryMessenger: messenger)
    self.picture = picture
    super.init()
    picture.onShow = { [unowned self] in follow() }
    channel.setMethodCallHandler { [unowned self] call, result in
      switch (call.method, call.arguments) {
      case ("offer", let size):
        offer(isPlaying: size != nil)
        result(nil)
      case ("enter", _):
        enter(result)
      case ("leave", _):
        leave()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let center = NotificationCenter.default
    observers = [
      center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) {
        [unowned self] _ in wasAway = true
      },
      // Whoever comes back wants to see it on its page. Any earlier iOS does not listen.
      center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) {
        [unowned self] _ in
        if wasAway {
          wasAway = false
          window?.stopPictureInPicture()
        }
      },
    ]
  }

  deinit { observers.forEach(NotificationCenter.default.removeObserver) }

  /// The app offers a video while the player still has no picture for it, so either of the two can come last.
  private func follow() {
    if let layer = picture.picture, isOffered || window != nil, window?.contentSource?.playerLayer !== layer {
      let source = AVPictureInPictureController.ContentSource(playerLayer: layer)
      if let window {
        window.contentSource = source
      } else {
        window = AVPictureInPictureController(contentSource: source)
        window?.delegate = self
      }
    }
    window?.canStartPictureInPictureAutomaticallyFromInline = isOffered
  }

  private func offer(isPlaying: Bool) {
    isOffered = isPlaying
    follow()
    if !isPlaying {
      leave()
    }
  }

  /// Out of sight iOS does not listen, and the window only goes once it has no video. Whoever goes back before it was there was
  /// not refused.
  private func leave() {
    answer(true)
    needsPicture = false
    window?.stopPictureInPicture()
    if UIApplication.shared.applicationState == .background {
      onEnd?()
    }
  }

  private func enter(_ result: @escaping FlutterResult) {
    answer(false)
    guard let window else { return result(false) }

    asker = result
    guard !window.isPictureInPicturePossible else { return window.startPictureInPicture() }

    possibility = window.observe(\.isPictureInPicturePossible) { [unowned self] window, _ in
      if window.isPictureInPicturePossible {
        possibility = nil
        window.startPictureInPicture()
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
      if self?.possibility != nil {
        self?.answer(false)
      }
    }
  }

  private func answer(_ isThere: Bool) {
    possibility = nil
    asker?(isThere)
    asker = nil
  }

  // MARK: What iOS says

  /// It may still fail. But the picture leaves the page now, and must go on although the app may be out of sight already.
  func pictureInPictureControllerWillStartPictureInPicture(_: AVPictureInPictureController) { isOn = true }

  func pictureInPictureControllerDidStartPictureInPicture(_: AVPictureInPictureController) { answer(true) }

  func pictureInPictureController(
    _: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error
  ) {
    isOn = false
    answer(false)
  }

  /// Also before it was there, when somebody comes back to the app at once.
  func pictureInPictureControllerDidStopPictureInPicture(_: AVPictureInPictureController) {
    isOn = false
    answer(true)
  }

  /// The page has kept its place for the picture.
  func pictureInPictureController(
    _: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler finish: @escaping (Bool) -> Void
  ) { finish(true) }
}
