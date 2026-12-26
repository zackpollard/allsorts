import XCTest

/// Fingers and keys for `tool/device/ios.sh`, which writes what they do into a file and waits for the answer. Made as a
/// test, because only those may touch other apps.
final class Hands: XCTestCase {
  private let environment = ProcessInfo.processInfo.environment
  private lazy var app = XCUIApplication(bundleIdentifier: environment["APP"]!)
  private var trouble: String?
  private var seen = ""

  /// Said to whoever asked, and no reason to stop.
  override func record(_ issue: XCTIssue) {
    trouble = issue.compactDescription.components(separatedBy: "Event dispatch snapshot")[0]
  }

  func testWork() throws {
    continueAfterFailure = true
    let folder = URL(fileURLWithPath: environment["HANDS"]!)
    let order = folder.appendingPathComponent("order")
    let answer = folder.appendingPathComponent("answer")
    // This one was in front until now.
    app.activate()
    try "ready".write(to: folder.appendingPathComponent("ready"), atomically: true, encoding: .utf8)
    while true {
      guard let words = try? String(contentsOf: order, encoding: .utf8) else {
        usleep(20_000)
        continue
      }

      try FileManager.default.removeItem(at: order)
      trouble = nil
      seen = ""
      let isKnown = follow(words.components(separatedBy: "\n"))
      try (isKnown ? trouble ?? seen + "done" : "unknown").appending("\n").write(to: answer, atomically: true, encoding: .utf8)
    }
  }

  /// Returns false when it does not know what to do.
  private func follow(_ words: [String]) -> Bool {
    let numbers = words.dropFirst().compactMap { Double($0) }
    let points = stride(from: 0, to: numbers.count - 1, by: 2).map { find(numbers[$0], numbers[$0 + 1]) }
    switch words[0] {
    case "outside" where words.count > 1:
      let own = app
      app = XCUIApplication(bundleIdentifier: "com.apple.springboard")
      defer { app = own }
      return follow(Array(words.dropFirst()))
    case "tap" where points.count == 1: points[0].tap()
    case "tap" where words.count > 1:
      let words = words.dropFirst().joined(separator: " ")
      let found = ["label ==", "label CONTAINS"].lazy
        .map { [app] in app.descendants(matching: .any).matching(NSPredicate(format: $0 + " %@", words)).firstMatch }
        .first { $0.exists }
      found?.tap() ?? { trouble = "Nothing here says " + words }()
    case "double-tap" where points.count == 1: points[0].doubleTap()
    case "hold" where points.count == 1: points[0].press(forDuration: numbers.count > 2 ? numbers[2] : 1)
    case "drag" where points.count == 2:
      points[0].press(forDuration: 0.05, thenDragTo: points[1], withVelocity: .slow, thenHoldForDuration: 0.3)
    case "throw" where points.count == 2:
      points[0].press(forDuration: 0.05, thenDragTo: points[1], withVelocity: .fast, thenHoldForDuration: 0)
    case "point" where points.count == 1: points[0].hover()
    case "click" where points.count == 1: points[0].click()
    case "other-click" where points.count == 1: points[0].rightClick()
    case "scroll" where points.count == 2:
      points[0].scroll(byDeltaX: numbers[2], deltaY: numbers[3])
    case "type" where words.count > 1: app.typeText(words.dropFirst().joined(separator: " "))
    case "key" where words.count > 1: press(words[1], with: words.dropFirst(2))
    case "turn" where words.count > 1:
      guard let side = Self.sides[words[1]] else { return false }
      XCUIDevice.shared.orientation = side
    case "read": seen = try! read(app.snapshot())
    case "home": XCUIDevice.shared.press(.home)
    case "lock": XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
    case "back": app.activate()
    default: return false
    }
    return true
  }

  /// What a screen reader would say, and where that is.
  private func read(_ part: XCUIElementSnapshot) -> String {
    let own = part.label.isEmpty ? "" : "\(part.frame.integral) \(part.label.replacingOccurrences(of: "\n", with: ", "))\n"
    return part.children.reduce(own) { $0 + read($1) }
  }

  private func find(_ x: Double, _ y: Double) -> XCUICoordinate {
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
  }

  private func press(_ key: String, with others: ArraySlice<String>) {
    if let usage = Self.lostKeys[key] {
      return pressDeep(usage)
    }

    let flags = others.reduce(into: XCUIElement.KeyModifierFlags()) { flags, name in
      flags.formUnion(Self.modifiers[name] ?? [])
    }
    app.typeKey(Self.keys[key]?.rawValue ?? key, modifierFlags: flags)
  }

  /// As if the keyboard itself said it. XCTest has this, and does not say so.
  private func pressDeep(_ usage: UInt32) {
    typealias Make = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> NSObject
    typealias Perform = @convention(c) (AnyObject, Selector, NSObject, UnsafeMutablePointer<NSError?>?) -> Bool
    let events: AnyClass = NSClassFromString("XCDeviceEvent")!
    let make = NSSelectorFromString("deviceEventWithPage:usage:duration:")
    let perform = NSSelectorFromString("performDeviceEvent:error:")
    let device = XCUIDevice.shared
    let event = unsafeBitCast((events as AnyObject).method(for: make), to: Make.self)(events, make, 7, usage, 0.05)
    _ = unsafeBitCast(device.method(for: perform), to: Perform.self)(device, perform, event, nil)
  }

  /// Those that `typeKey` says it pressed, and nobody ever sees.
  private static let lostKeys: [String: UInt32] = [
    "return": 0x28, "escape": 0x29, "delete": 0x2A, "home": 0x4A, "pageup": 0x4B, "end": 0x4D, "pagedown": 0x4E,
  ]
  private static let sides: [String: UIDeviceOrientation] = [
    "upright": .portrait, "left": .landscapeLeft, "right": .landscapeRight, "over": .portraitUpsideDown,
  ]
  private static let modifiers: [String: XCUIElement.KeyModifierFlags] = [
    "cmd": .command, "shift": .shift, "alt": .option, "ctrl": .control,
  ]
  private static let keys: [String: XCUIKeyboardKey] = [
    "up": .upArrow, "down": .downArrow, "left": .leftArrow, "right": .rightArrow, "tab": .tab, "space": .space,
  ]
}
