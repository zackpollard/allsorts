import Network
import UIKit

/// Whether whoever owns the device keeps the app from the network at home. iOS only says so to a connection that waits
/// there, and it asks its owner at the first one.
enum HomeAccess {
  /// Any port will do. This is the one that servers answer on when somebody looks for them.
  private static let port: NWEndpoint.Port = 7359
  private static let limit = 1.0

  /// Says no as well while the question is still on the screen.
  static func isDenied(to neighbour: String, _ tell: @escaping (Bool) -> Void) {
    let connection = NWConnection(host: NWEndpoint.Host(neighbour), port: port, using: .tcp)
    var isTold = false
    func finish(_ isDenied: Bool) {
      guard !isTold else { return }

      isTold = true
      connection.cancel()
      tell(isDenied && UIApplication.shared.applicationState == .active)
    }

    connection.stateUpdateHandler = { state in
      switch state {
      case .waiting: finish(connection.currentPath?.unsatisfiedReason == .localNetworkDenied)
      case .ready, .failed: finish(false)
      default: break
      }
    }
    connection.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + limit) { finish(false) }
  }
}
