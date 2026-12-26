import Foundation

/// Longer than anything takes to get from one place that it can start at to the next.
private let usualPatience: TimeInterval = 6
/// Slides that somebody made a video of stay for long.
private let slides = 3.0

/// Notices when something does not come although it should. AVPlayer stays silent about a picture that it cannot decode,
/// and about a server that has no more of a file.
struct Watch {
  private let patience: TimeInterval
  private var since: Date?

  init(patience: TimeInterval) { self.patience = patience }

  /// For the picture of a video with so many a second.
  init(frameRate: Double?) {
    self.init(patience: max(usualPatience, frameRate.map { $0 > 0 ? slides / $0 : 0 } ?? 0))
  }

  /// [isDue] is whether there should be something, and [isThere] whether it came.
  mutating func isStuck(isDue: Bool, isThere: Bool, now: Date = Date()) -> Bool {
    guard isDue, !isThere, let since else {
      self.since = isDue && !isThere ? now : nil
      return false
    }

    return now.timeIntervalSince(since) >= patience
  }
}
