import Flutter
import UIKit

/// Has iOS load what people take along, for `lib/platform/ios/ios_titles.dart`. iOS goes on with that while the app sleeps and
/// after it has ended the app, and wakes it once nothing is left to load. What has come lies in a folder, each with what the
/// server said about it, until the app drops it. All of this happens on the main thread, also what iOS has to say.
final class Titles: NSObject, URLSessionDownloadDelegate {
  /// The one for the whole app. iOS may start that only to hand over what has come, without a window for anybody.
  static let shared = Titles()

  /// How many come at once of each kind, as `FetchLane` has it.
  private static let lanes = ["videos": 1, "songs": 3, "extras": 3]
  /// Some subtitles have to be taken out of a long film first.
  private static let patience = 180.0
  /// How often to say how much has come.
  private static let interval = 0.5
  private static let noteEnding = ".note"

  /// Asked for each time: iOS wants its helpers for loading to keep nothing that is not safe between threads.
  private var files: FileManager { .default }
  /// Where the app keeps everything. Finding it asks the keychain, so that happens once.
  private var home: URL?
  private var channel: FlutterMethodChannel?
  private var tasks: [String: URLSessionTask] = [:]
  private var toldAt: [String: Date] = [:]
  /// What iOS wants to hear once the app has taken what it was woken for.
  private var endings: [String: () -> Void] = [:]
  /// Whether the app has something to do for titles as soon as it may.
  private var isBusy = false
  private let overtime = Overtime()

  /// Made only when they are needed. From then on they tell of all that iOS has done meanwhile.
  private lazy var sessions = Dictionary(
    uniqueKeysWithValues: Self.lanes.map { lane, count in
      let wishes = URLSessionConfiguration.background(withIdentifier: "\(Bundle.main.bundleIdentifier!).titles.\(lane)")
      wishes.httpMaximumConnectionsPerHost = count
      wishes.timeoutIntervalForRequest = Self.patience
      wishes.httpShouldSetCookies = false
      wishes.urlCache = nil
      return (lane, URLSession(configuration: wishes, delegate: self, delegateQueue: .main))
    })

  private override init() {
    super.init()
    NotificationCenter.default.addObserver(
      self, selector: #selector(goOutOfSight), name: UIApplication.didEnterBackgroundNotification, object: nil)
  }

  func listen(to messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "client/titles", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [unowned self] call, result in answer(call, result) }
  }

  /// The program only sleeps, and has some time now.
  func wake() { channel?.invokeMethod("wake", arguments: nil) }

  /// iOS has nothing left to load for one of the sessions, and says so with the next words of that.
  func wake(for session: String, _ ending: @escaping () -> Void) {
    endings[session] = ending
    _ = sessions
    goOutOfSight()
  }

  private func answer(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    do {
      switch (call.method, call.arguments) {
      case ("place", _):
        try describePlace(result)
      case ("busy", let isBusy as Bool):
        self.isBusy = isBusy
        isBusy ? overtime.take() : overtime.giveBack()
        Refresh.shared.note(isBusy: isBusy)
        result(nil)
      case ("waiting", let isWaiting as Bool):
        Refresh.shared.note(isWaiting: isWaiting)
        result(nil)
      case ("recall", _):
        try recall(result)
      case ("begin", let wish as [String: Any]):
        try begin(wish)
        result(nil)
      case ("drop", let id as String):
        try drop(id)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(FlutterError(code: "failed", message: error.localizedDescription, details: nil))
    }
  }

  /// Also when iOS has woken the app there.
  @objc private func goOutOfSight() {
    overtime.renew()
    if isBusy {
      overtime.take()
    }
  }

  // MARK: What there is

  /// Beside everything else that the app keeps: no backup takes it along.
  private func findFolder(_ name: String) throws -> URL {
    let home = try self.home ?? Folders.find().data
    self.home = home
    let folder = home.appendingPathComponent(name)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// Where whole titles go, and where the app finds what iOS has loaded for it. iOS gives up pictures and the like of other
  /// apps for something that people asked for, so what those take counts as free. It has to find out how much that is, which
  /// the pages of the app do not wait for.
  private func describePlace(_ result: @escaping FlutterResult) throws {
    let (titles, loads) = (try findFolder("titles"), try findFolder("loads"))
    DispatchQueue.global(qos: .userInitiated).async {
      let known = try? titles.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
      let place: [String: Any] = [
        "titles": titles.path, "loads": loads.path,
        "free": known?.volumeAvailableCapacityForImportantUsage ?? 0, "total": known?.volumeTotalCapacity ?? 0,
      ]
      DispatchQueue.main.async { result(place) }
    }
  }

  private func recall(_ result: @escaping FlutterResult) throws {
    let folder = try findFolder("loads")
    let group = DispatchGroup()
    var known: [[String: Any]] = []
    for session in sessions.values {
      group.enter()
      session.getAllTasks { [self] tasks in
        for task in tasks where task.state == .running || task.state == .suspended {
          let (id, facts) = findWords(of: task)
          self.tasks[id] = task
          known.append(describe(task, received: task.countOfBytesReceived).merging(["facts": facts]) { $1 })
        }
        group.leave()
      }
    }
    group.notify(queue: .main) { [self] in
      let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
      for name in names where name.hasSuffix(Self.noteEnding) {
        known.append(NSDictionary(contentsOf: folder.appendingPathComponent(name)) as? [String: Any] ?? [:])
      }
      result(known)
    }
  }

  private func begin(_ wish: [String: Any]) throws {
    guard let id = wish["id"] as? String, let facts = wish["facts"] as? String, let lane = wish["lane"] as? String,
      let session = sessions[lane], let address = (wish["uri"] as? String).flatMap(URL.init(string:))
    else { throw URLError(.badURL) }

    // iOS may only now have said that it was there all along.
    if let known = NSDictionary(contentsOf: note(of: try findFolder("loads").appendingPathComponent(id))) as? [String: Any] {
      return tell(known)
    }

    var question = URLRequest(url: address)
    question.setValue(wish["authorization"] as? String, forHTTPHeaderField: "Authorization")
    question.setValue(wish["range"] as? String, forHTTPHeaderField: "Range")
    // Else iOS asks for a packed answer, and the length that the server tells is that of the package.
    question.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    let mayCost = wish["mayCost"] as? Bool ?? false
    question.allowsExpensiveNetworkAccess = mayCost
    question.allowsConstrainedNetworkAccess = mayCost
    let task = session.downloadTask(with: question)
    // iOS keeps that with the task when it ends the app.
    task.taskDescription = "\(id)\n\(facts)"
    tasks[id]?.cancel()
    tasks[id] = task
    task.resume()
  }

  private func drop(_ id: String) throws {
    tasks.removeValue(forKey: id)?.cancel()
    toldAt[id] = nil
    let file = try findFolder("loads").appendingPathComponent(id)
    for gone in [file, note(of: file)] where files.fileExists(atPath: gone.path) {
      try files.removeItem(at: gone)
    }
  }

  private func note(of file: URL) -> URL { URL(fileURLWithPath: file.path + Self.noteEnding) }

  // MARK: What iOS says

  func urlSession(
    _ session: URLSession, downloadTask task: URLSessionDownloadTask, didWriteData count: Int64,
    totalBytesWritten received: Int64, totalBytesExpectedToWrite expected: Int64
  ) {
    let (id, _) = findWords(of: task)
    if tasks[id] === task, Date().timeIntervalSince(toldAt[id] ?? .distantPast) >= Self.interval {
      toldAt[id] = Date()
      tell(describe(task, received: received))
    }
  }

  /// iOS throws the file away as soon as this returns.
  func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    let (id, _) = findWords(of: task)
    if tasks[id] !== task {
      // The app has ordered it anew before iOS said that this one was over, or will do so. That may be with another sign-in
      // or from another address, so what this one was refused says nothing.
      guard hasPortion(task) else { return }

      tasks.removeValue(forKey: id)?.cancel()
    }
    do {
      let file = try findFolder("loads").appendingPathComponent(id)
      try? files.removeItem(at: file)
      try files.moveItem(at: location, to: file)
      let size = try files.attributesOfItem(atPath: file.path)[.size] as? Int64 ?? 0
      let report = describe(task, received: size).merging(["phase": "over"]) { $1 }
      try PropertyListSerialization.data(fromPropertyList: report, format: .binary, options: 0).write(to: note(of: file))
      tell(report)
    } catch {
      tell(["id": id, "phase": "lost", "reason": error.localizedDescription])
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let (id, _) = findWords(of: task)
    guard tasks[id] === task else { return }

    tasks[id] = nil
    toldAt[id] = nil
    if let error {
      tell(["id": id, "phase": "lost", "reason": error.localizedDescription])
    }
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    guard let ending = session.configuration.identifier.flatMap({ endings.removeValue(forKey: $0) }) else { return }

    // Where iOS had ended the app, nobody has ordered what comes after all this.
    Program.current == nil ? Refresh.shared.wake { _ in ending() } : ending()
  }

  private func tell(_ report: [String: Any]) { channel?.invokeMethod("load", arguments: report) }

  /// What a server sends along with a refusal is nothing that anybody asked for.
  private func describe(_ task: URLSessionTask, received: Int64) -> [String: Any] {
    var report: [String: Any] = ["id": findWords(of: task).id, "phase": "running", "received": received]
    guard let said = task.response as? HTTPURLResponse else { return report }

    report["statusCode"] = said.statusCode
    let whole = said.statusCode == 200 && said.expectedContentLength >= 0 ? said.expectedContentLength : nil
    report["total"] = said.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int64($0) } ?? whole
    if said.statusCode != 200 && said.statusCode != 206 {
      report["received"] = 0
    }
    return report
  }

  private func hasPortion(_ task: URLSessionTask) -> Bool {
    guard let said = task.response as? HTTPURLResponse else { return false }

    return isPortion(
      task.originalRequest?.value(forHTTPHeaderField: "Range"), status: said.statusCode,
      span: said.value(forHTTPHeaderField: "Content-Range"))
  }

  private func findWords(of task: URLSessionTask) -> (id: String, facts: String) {
    let words = (task.taskDescription ?? "").split(separator: "\n", maxSplits: 1).map(String.init)
    return (words.first ?? "", words.count > 1 ? words[1] : "")
  }
}
