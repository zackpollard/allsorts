import Flutter
import Network

/// Says how this device gets out, and when that is another way, for `lib/platform/shared/host_network.dart`. The kinds are
/// those of `NetworkKind` in Dart.
final class WayOut {
  /// iOS says it at once. If it ever does not, the app opens all the same.
  private static let limit = 1.0

  private let channel: FlutterMethodChannel
  private let monitor = NWPathMonitor()
  private var way: [String: String]?
  private var waiting: [FlutterResult] = []

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "client/network", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] call, result in
      guard call.method == "describe" else { return result(FlutterMethodNotImplemented) }

      if let way { result(way) } else { waiting.append(result) }
    }
    monitor.pathUpdateHandler = { [weak self] path in self?.hear(path) }
    monitor.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit) { [weak self] in
      if let self, way == nil { hear(monitor.currentPath) }
    }
  }

  deinit { monitor.cancel() }

  private func hear(_ path: NWPath) {
    let now = Self.describe(path)
    guard now != way else { return }

    let isFirst = way == nil
    way = now
    waiting.forEach { $0(now) }
    waiting = []
    if !isFirst {
      channel.invokeMethod("change", arguments: now)
    }
  }

  /// A mobile network and the hotspot of a phone cost something, and so does whatever its owner has set to save data. What
  /// the router is called tells one Wi-Fi from another, for whose name an app needs a permission.
  private static func describe(_ path: NWPath) -> [String: String] {
    guard path.status != .unsatisfied else { return ["kind": "none", "id": ""] }

    let routers = path.gateways.map { "\($0)" }.sorted()
    let ways = path.availableInterfaces.prefix(1).map(\.name) + routers
    return ["kind": path.isExpensive || path.isConstrained ? "costly" : "free", "id": ways.joined(separator: " ")]
  }
}
