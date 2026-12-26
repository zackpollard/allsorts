import Flutter
import UIKit

/// What `lib/platform/shared/computer.dart` and `lib/platform/ios/ios_device.dart` ask of the device.
final class Device {
  private let channel: FlutterMethodChannel
  private let isComingBack: Bool

  init(_ messenger: FlutterBinaryMessenger, isComingBack: Bool) {
    self.isComingBack = isComingBack
    channel = FlutterMethodChannel(name: "client/device", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] call, result in answer(call, result) }
  }

  private func answer(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch (call.method, call.arguments) {
    case ("describe", _):
      do {
        result(try describe())
      } catch {
        result(failure(error.localizedDescription))
      }
    case ("keepScreenOn", let isOn as Bool):
      UIApplication.shared.isIdleTimerDisabled = isOn
      result(nil)
    case ("open", _) where isSilent:
      result(failure("Whatever opens it may not be silent"))
    case ("open", let page as String):
      open(page, result)
    case ("openSettings", _):
      open(UIApplication.openSettingsURLString, result)
    case ("isKeptFrom", let neighbour as String):
      HomeAccess.isDenied(to: neighbour) { result($0) }
    case ("icon", _):
      result(UIApplication.shared.alternateIconName)
    case ("showIcon", let name as String?):
      showIcon(name, result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func showIcon(_ name: String?, _ result: @escaping FlutterResult) {
    UIApplication.shared.setAlternateIconName(name) { [self] error in
      DispatchQueue.main.async { result(error.map { self.failure($0.localizedDescription) }) }
    }
  }

  private func describe() throws -> [String: Any] {
    let device = UIDevice.current
    let folders = try Folders.find()
    return [
      "kind": device.model, "system": "\(device.systemName) \(device.systemVersion)",
      "memory": Int64(ProcessInfo.processInfo.physicalMemory), "data": folders.data.path, "cache": folders.cache.path,
      "isComingBack": isComingBack, "hasCamera": CodeReader.hasCamera, "hasSmallWindow": SmallWindow.isSupported,
    ]
  }

  private func open(_ page: String, _ result: @escaping FlutterResult) {
    guard let url = URL(string: page) else { return result(failure("This is no address")) }

    UIApplication.shared.open(url) { [self] isOpen in result(isOpen ? nil : failure("Nothing here opens it")) }
  }

  private func failure(_ message: String) -> FlutterError {
    FlutterError(code: "failed", message: message, details: nil)
  }
}
