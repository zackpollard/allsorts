import Flutter
import UIKit

/// The screen of a device that somebody holds. The names are those of `lib/platform/shared/host_screen_care.dart`. How loud it is
/// only its owner may change.
final class ScreenCare {
  /// The controller that fills the window. iOS asks it for what is decided here.
  weak var page: UIViewController?
  private(set) var hasBars = true
  /// Null while the app turns with the device.
  private(set) var sides: UIInterfaceOrientationMask?
  private let channel: FlutterMethodChannel
  private var light = Light()
  private var observers: [NSObjectProtocol] = []
  private var hand: NSObjectProtocol?
  /// Before iOS 16 there is no way to ask for it. A window on an iPad does not turn, and what folds only does so when it is shut.
  private var canTurn = UIDevice.current.userInterfaceIdiom == .phone

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "client/screen", binaryMessenger: messenger)
    if #unavailable(iOS 16) {
      canTurn = false
    }
    channel.setMethodCallHandler { [unowned self] call, result in answer(call, result) }
    listen(to: UIApplication.willResignActiveNotification) { [unowned self] in show(light.leave()) }
    listen(to: UIApplication.didBecomeActiveNotification) { [unowned self] in show(light.comeBack(now: brightness)) }
  }

  deinit {
    letGo()
    observers.forEach(NotificationCenter.default.removeObserver)
  }

  private func listen(to name: Notification.Name, _ hear: @escaping () -> Void) {
    observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in hear() })
  }

  private func answer(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch (call.method, call.arguments) {
    case ("describe", _):
      return result(describe())
    case ("getBrightness", _):
      return result(brightness)
    case ("setBrightness", let level as Double?):
      show(light.want(level, now: brightness))
    case ("showBars", let isOn as Bool):
      showBars(isOn: isOn)
    case ("turn", let way as String):
      turn(to: ["lying": .landscape, "upright": .portrait][way])
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  private func describe() -> [String: Any] { ["canTurn": canTurn, "hasVolume": false] }

  // MARK: The light

  private var brightness: Double { UIScreen.main.brightness }

  private func show(_ level: Double?) {
    if let level {
      UIScreen.main.brightness = level
    }
  }

  // MARK: What iOS has along the edges

  private func showBars(isOn: Bool) {
    hasBars = isOn
    UIView.animate(withDuration: 0.2) { [page] in page?.setNeedsStatusBarAppearanceUpdate() }
    page?.setNeedsUpdateOfHomeIndicatorAutoHidden()
  }

  // MARK: Which way up

  /// Once somebody holds the device like that, it goes by their hand again: so a video that was turned by a button comes back
  /// with the phone. Where turning is switched off iOS says nothing about their hand, and it stays until the button.
  private func turn(to sides: UIInterfaceOrientationMask?) {
    letGo()
    self.sides = sides
    guard #available(iOS 16, *) else { return }

    page?.setNeedsUpdateOfSupportedInterfaceOrientations()
    guard let sides, let window = page?.view.window?.windowScene else { return }

    window.requestGeometryUpdate(.iOS(interfaceOrientations: sides)) { [weak self] _ in
      DispatchQueue.main.async { self?.refuse() }
    }
    UIDevice.current.beginGeneratingDeviceOrientationNotifications()
    hand = NotificationCenter.default.addObserver(
      forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      let held = UIDevice.current.orientation
      if sides == .landscape ? held.isLandscape : held == .portrait {
        turn(to: nil)
      }
    }
  }

  private func letGo() {
    if let hand {
      NotificationCenter.default.removeObserver(hand)
      UIDevice.current.endGeneratingDeviceOrientationNotifications()
      self.hand = nil
    }
  }

  /// This screen is not one that turns for an app.
  private func refuse() {
    turn(to: nil)
    canTurn = false
    channel.invokeMethod("change", arguments: describe())
  }
}
