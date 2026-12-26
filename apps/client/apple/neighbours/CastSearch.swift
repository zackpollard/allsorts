#if os(macOS)
  import Cocoa
  import FlutterMacOS
#else
  import Flutter
  import UIKit
#endif

/// Looks for devices for Google Cast exactly while Dart listens. The names are those of
/// `lib/platform/shared/system_cast_search.dart`.
final class CastSearch: NSObject, FlutterStreamHandler {
  private var search: ServiceSearch?

  init(_ messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterEventChannel(name: "client/cast_search", binaryMessenger: messenger).setStreamHandler(self)
  }

  func onListen(withArguments isHereOnly: Any?, eventSink tell: @escaping FlutterEventSink) -> FlutterError? {
    search = ServiceSearch(for: "_googlecast._tcp", in: isHereOnly as! Bool ? onlyHere : 0, isAppInUse: isAppInUse) {
      switch $0 {
      case .there(let offers):
        tell(offers.map { ["addresses": $0.addresses, "port": $0.port, "texts": $0.texts] as [String: Any] })
      case .refused:
        tell(FlutterError(code: "refused", message: "The owner has said no", details: nil))
      }
    }
    return nil
  }

  func onCancel(withArguments _: Any?) -> FlutterError? {
    search = nil
    return nil
  }
}

private func isAppInUse() -> Bool {
  #if os(macOS)
    NSApp.isActive
  #else
    UIApplication.shared.applicationState == .active
  #endif
}
