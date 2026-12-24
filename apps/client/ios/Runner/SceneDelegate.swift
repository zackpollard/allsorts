import UIKit

/// The one window of the app.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  /// Named after the app, as the system wants it. Nothing else is in it: the app writes down itself what was on.
  private static let note = Bundle.main.bundleIdentifier! + ".back"

  var window: UIWindow?

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    let window = UIWindow(windowScene: scene as! UIWindowScene)
    window.rootViewController = AppController(isComingBack: session.stateRestorationActivity != nil)
    session.stateRestorationActivity = nil
    self.window = window
    window.makeKeyAndVisible()
  }

  /// Asked for when the app goes out of sight. The system throws it away when someone closes the app, and keeps it when it
  /// ends the app by itself.
  func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? { NSUserActivity(activityType: Self.note) }
}
