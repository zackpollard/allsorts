import BackgroundTasks

/// Has the app do what it can for titles while nobody sees it: tell a server what somebody watched without it, and order more of
/// what is wanted. iOS has to let it, for half a minute each time. For a server that waits it decides by itself when that is:
/// rather when there is power and a network, and about when the app is usually opened. Never for an app that somebody has closed
/// by hand.
final class Refresh {
  static let shared = Refresh()

  /// A little less than iOS gives.
  private static let patience = 25.0

  /// iOS wants it in `Info.plist` as well. Whoever signs the app gives that another name, but not this.
  private let name = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as! [String])[0]
  /// What iOS wants to hear in the end: whether all of it was done.
  private var endings: [(Bool) -> Void] = []
  /// Runs for this alone where iOS had ended the app before.
  private var program: Program?
  private var limit: DispatchWorkItem?
  /// Whether a server still waits, and whether something is on its way. Null until the program has said so.
  private var isWaiting: Bool?
  private var isBusy: Bool?

  /// iOS wants to hear of it before the app has started.
  func begin() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: .main) { [self] task in
      task.expirationHandler = { [self] in end() }
      // For what is still left after this one.
      ask()
      wake(task.setTaskCompleted)
    }
  }

  func wake(_ ending: @escaping (Bool) -> Void) {
    endings.append(ending)
    isWaiting = nil
    limit?.cancel()
    let limit = DispatchWorkItem { [self] in end() }
    self.limit = limit
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: limit)
    if Program.current == nil {
      isBusy = nil
      program = Program(entry: "workUnseen")
    } else {
      Titles.shared.wake()
    }
  }

  /// The program says so after each try.
  func note(isWaiting: Bool) {
    isWaiting ? ask() : BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: name)
    self.isWaiting = isWaiting
    endWhenDone()
  }

  func note(isBusy: Bool) {
    self.isBusy = isBusy
    endWhenDone()
  }

  private func endWhenDone() {
    if isWaiting != nil, isBusy == false {
      // The program is still in the middle of saying it.
      DispatchQueue.main.async { [self] in end() }
    }
  }

  /// Also when somebody opens the app: then all of it begins anew, with a window.
  func end() {
    limit?.cancel()
    program?.end()
    program = nil
    endings.forEach { $0(isWaiting == false) }
    endings = []
  }

  private func ask() { try? BGTaskScheduler.shared.submit(BGAppRefreshTaskRequest(identifier: name)) }
}
