import Flutter
import GameController

/// Tells `lib/platform/ios/surroundings.dart` what is around the app right now, and again whenever that changes.
final class Surroundings {
  private let channel: FlutterMethodChannel
  private var observers: [NSObjectProtocol] = []
  private var isAsked = false

  /// Where the buttons of the window are, on an iPad that shows several.
  var windowButtons: CGRect? {
    didSet { if windowButtons != oldValue { tell() } }
  }

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "client/surroundings", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] _, result in
      isAsked = true
      result(describe())
    }
    for name in [
      NSNotification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect, .GCMouseDidConnect, .GCMouseDidDisconnect,
    ] {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in tell() })
    }
  }

  deinit {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  private func tell() {
    if isAsked {
      channel.invokeMethod("changed", arguments: describe())
    }
  }

  private func describe() -> [String: Any] {
    [
      "hasPointer": !GCMouse.mice().isEmpty, "hasKeyboard": GCKeyboard.coalesced != nil,
      "windowButtons": windowButtons.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? NSNull(),
    ]
  }
}
