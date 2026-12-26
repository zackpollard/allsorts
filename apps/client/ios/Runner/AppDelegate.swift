import UIKit

/// `Info.plist` names who makes the window.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
  func application(
    _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    Refresh.shared.begin()
    return true
  }

  /// iOS has loaded what it was asked for. It may have started the app only to say so, without a window for anybody.
  func application(
    _ application: UIApplication, handleEventsForBackgroundURLSession session: String, completionHandler: @escaping () -> Void
  ) {
    Titles.shared.wake(for: session, completionHandler)
  }
}
