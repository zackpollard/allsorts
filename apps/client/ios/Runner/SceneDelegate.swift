import UIKit

/// The one window of the app.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  /// Named after the app, as the system wants it. Nothing else is in it: the app writes down itself what was on.
  private static let note = Bundle.main.bundleIdentifier! + ".back"
  /// How long the server has to hear where a film was left, also over a slow line.
  private static let lastWords = 10.0

  var window: UIWindow?

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    let window = UIWindow(windowScene: scene as! UIWindowScene)
    window.rootViewController = AppController(isComingBack: session.stateRestorationActivity != nil)
    session.stateRestorationActivity = nil
    self.window = window
    window.makeKeyAndVisible()
  }

  /// Without this iOS stops the app about a second after it went out of sight, whatever is on its way then.
  func sceneDidEnterBackground(_ scene: UIScene) {
    let app = UIApplication.shared
    var task = UIBackgroundTaskIdentifier.invalid
    let end = {
      app.endBackgroundTask(task)
      task = .invalid
    }
    task = app.beginBackgroundTask(expirationHandler: end)
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.lastWords, execute: end)
  }

  /// Asked for when the app goes out of sight. The system throws it away when someone closes the app, and keeps it when it
  /// ends the app by itself.
  func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? { NSUserActivity(activityType: Self.note) }
}
