import UIKit

/// The half minute that iOS gives an app that goes out of sight, or that it has woken. Once that is over iOS ends whoever asks for
/// more of it.
final class Overtime {
  private var task = UIBackgroundTaskIdentifier.invalid
  private var isUsedUp = false

  func take() {
    guard task == .invalid, !isUsedUp || UIApplication.shared.applicationState != .background else { return }

    task = UIApplication.shared.beginBackgroundTask { [weak self] in
      self?.isUsedUp = true
      self?.giveBack()
    }
  }

  func giveBack() {
    guard task != .invalid else { return }

    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }

  /// Another one: somebody has put the app away once more, or iOS has woken it.
  func renew() { isUsedUp = false }
}
