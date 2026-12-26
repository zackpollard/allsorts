import AVFoundation
import Flutter

/// Asks iOS for the sound, and says when someone calls or another app has it. The names are those of
/// `lib/platform/shared/device_sound.dart`.
final class Sound {
  private let channel: FlutterMethodChannel
  private let session = AVAudioSession.sharedInstance()
  /// Asking can take a while, and the interface does not wait for it.
  private let queue = DispatchQueue(label: "sound", qos: .userInitiated)
  private var observers: [NSObjectProtocol] = []
  /// Only for the queue.
  private var isClaimed = false
  /// Whether someone else has it for a while. Only then the end of that means anything here.
  private var isLent = false

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "client/sound", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] call, result in
      switch (call.method, call.arguments) {
      case ("claim", let isVideo as Bool):
        ask {
          self.claim(isVideo: isVideo)
        } then: { [unowned self] isOurs in
          isLent = isLent && !isOurs
          result(isOurs ? "ours" : "lost")
        }
      case ("giveBack", _):
        ask { self.giveBack() } then: { result(nil) }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    listen(to: AVAudioSession.interruptionNotification) { [unowned self] in onInterruption($0) }
    listen(to: AVAudioSession.routeChangeNotification) { [unowned self] in onRouteChange($0) }
  }

  deinit {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  private func ask<Answer>(_ question: @escaping () -> Answer, then tell: @escaping (Answer) -> Void) {
    queue.async {
      let answer = question()
      DispatchQueue.main.async { tell(answer) }
    }
  }

  /// To play is the purpose of this app, so the switch on the side does not silence it, and it is heard with the screen
  /// off. During a call iOS says no.
  private func claim(isVideo: Bool) -> Bool {
    do {
      let mode: AVAudioSession.Mode = isVideo ? .moviePlayback : .default
      if session.category != .playback || session.mode != mode {
        try session.setCategory(.playback, mode: mode, options: soundOptions)
      }
      try session.setActive(true)
      isClaimed = true
      return true
    } catch {
      return false
    }
  }

  /// Whoever was quiet for this app goes on now. That something here still stops does not keep iOS from it.
  private func giveBack() {
    guard isClaimed else { return }

    isClaimed = false
    try? session.setActive(false, options: .notifyOthersOnDeactivation)
  }

  private func listen(to name: Notification.Name, _ hear: @escaping ([AnyHashable: Any]) -> Void) {
    observers.append(
      NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) {
        hear($0.userInfo ?? [:])
      })
  }

  /// Someone calls, or another app plays. Whether what played may go on is only said at the end of that, if at all. For
  /// any other reason, such as headphones that are gone, it may not.
  private func onInterruption(_ facts: [AnyHashable: Any]) {
    if facts.number(AVAudioSessionInterruptionTypeKey) == AVAudioSession.InterruptionType.began.rawValue {
      return onBegan(facts)
    }

    guard isLent else { return }

    let options = AVAudioSession.InterruptionOptions(rawValue: facts.number(AVAudioSessionInterruptionOptionKey) ?? 0)
    say(options.contains(.shouldResume) ? "ours" : "lost")
  }

  #if os(iOS)
    private func onBegan(_ facts: [AnyHashable: Any]) {
      let number = facts.number(AVAudioSessionInterruptionReasonKey) ?? AVAudioSession.InterruptionReason.default.rawValue
      switch AVAudioSession.InterruptionReason(rawValue: number) {
      // iOS 15 tells an app that runs again why it was stopped while nothing played.
      case .appWasSuspended: ()
      case .default: say("lent")
      default: say("lost")
      }
    }
  #else
    /// tvOS gives no reason.
    private func onBegan(_ facts: [AnyHashable: Any]) { say("lent") }
  #endif

  /// The headphones are gone, or whatever else it was heard with.
  private func onRouteChange(_ facts: [AnyHashable: Any]) {
    let reason = facts.number(AVAudioSessionRouteChangeReasonKey)
    if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
      say("lost")
    }
  }

  private func say(_ claim: String) {
    isLent = claim == "lent"
    channel.invokeMethod("change", arguments: claim)
  }
}

extension [AnyHashable: Any] {
  fileprivate func number(_ key: String) -> UInt? { self[key] as? UInt }
}
