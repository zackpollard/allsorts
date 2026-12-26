/// How bright the screen is. There is one light for all apps, and iOS does not give back what one of them has changed. Everything
/// here returns what the screen is to be set to now, or nil when it stays as it is.
struct Light {
  /// Smaller differences are those that a screen makes of a number.
  private static let same = 0.01

  /// What the app wants, from 0 to 1.
  private var own: Double?
  /// What it was before that.
  private var usual: Double?
  private var isAway = false

  /// Nil for no wish any more.
  mutating func want(_ level: Double?, now: Double) -> Double? {
    guard let level else {
      defer { (own, usual) = (nil, nil) }
      return isAway ? nil : usual
    }

    if own == nil {
      usual = now
    }
    own = level
    return isAway ? nil : level
  }

  /// Something else is in front of the app.
  mutating func leave() -> Double? {
    isAway = true
    return own == nil ? nil : usual
  }

  /// Whoever has changed it meanwhile wants it like that.
  mutating func comeBack(now: Double) -> Double? {
    isAway = false
    if let usual, abs(now - usual) > Self.same {
      (own, self.usual) = (nil, nil)
    }
    return own
  }
}
