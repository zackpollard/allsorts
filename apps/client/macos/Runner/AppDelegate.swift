import Cocoa
import FlutterMacOS

/// After this the app has got stuck: telling the server where someone stopped has a shorter limit of its own.
private let quitSeconds: UInt32 = 5

final class AppDelegate: FlutterAppDelegate {
  private var window: MainWindow!
  private var isQuitting = false
  private var isWantedAgain = false

  override func applicationWillFinishLaunching(_ notification: Notification) {
    if let other = findOther() {
      handOver(to: other)
    }
    MenuBar.showFirst()
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    window = MainWindow()
    window.bringBack()
  }

  /// Another copy that runs already, such as the one on the disk image. Two would overwrite each other's settings.
  private func findOther() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!)
      .first { $0 != .current && !$0.isTerminated }
  }

  /// Opening an app that runs brings its window to the front.
  private func handOver(to other: NSRunningApplication) -> Never {
    let isOpen = DispatchSemaphore(value: 0)
    NSWorkspace.shared.openApplication(at: other.bundleURL!, configuration: .init()) { _, _ in isOpen.signal() }
    isOpen.wait()
    exit(0)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

  /// The app stays in the Dock without its window, and music goes on.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  /// Someone clicked its picture in the Dock, or opened it again.
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if isQuitting {
      isWantedAgain = true
    } else {
      window?.bringBack()
    }
    return false
  }

  /// The window goes at once. Behind it the app stays for as long as it takes to tell the server where someone stopped,
  /// and the system ends it if it got stuck. Flutter's own way says no first and quits later, which would stop the Mac
  /// from logging out or shutting down.
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let window = window else { return .terminateNow }
    guard !isQuitting else { return .terminateCancel }

    isQuitting = true
    alarm(quitSeconds)
    window.orderOut(nil)
    window.askToLeave {
      if self.isWantedAgain {
        self.openOnceGone()
      }
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  private func openOnceGone() {
    let wait = "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.1; done; open \"$0\""
    _ = try? Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", wait, Bundle.main.bundlePath])
  }
}
