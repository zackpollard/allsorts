import UIKit

/// `Info.plist` names who makes the window.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
  /// iOS has loaded what it was asked for. It may have started the app only to say so.
  func application(
    _ application: UIApplication, handleEventsForBackgroundURLSession session: String, completionHandler: @escaping () -> Void
  ) {
    Titles.shared.wake(for: session, completionHandler)
  }
}
