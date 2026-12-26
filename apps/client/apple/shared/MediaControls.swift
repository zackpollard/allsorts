import MediaPlayer

#if os(macOS)
  import Cocoa
  import FlutterMacOS

  private typealias Picture = NSImage
#else
  import Flutter
  import UIKit

  private typealias Picture = UIImage
#endif

private let microseconds = 1_000_000.0

/// Shows what plays on the lock screen and beside the clock of a Mac or in the control centre, and passes on what is
/// pressed there, on a keyboard or on headphones. Told by `lib/platform/shared/host_controls.dart`.
final class MediaControls {
  private let channel: FlutterMethodChannel
  /// Neither is asked for before something plays, so that the start of the app does not wait for them.
  private lazy var center = MPNowPlayingInfoCenter.default()
  private lazy var commands = listen()
  /// The system keeps them for as long as the app runs, also without this.
  private var targets: [(command: MPRemoteCommand, target: Any)] = []
  /// All about the title. It only comes when it is another one.
  private var title: [String: Any] = [:]

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "client/controls", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] call, result in
      call.method == "show" ? show(call.arguments as! [String: Any]) : clear()
      result(nil)
    }
  }

  deinit {
    clear()
    for (command, target) in targets {
      command.removeTarget(target)
    }
  }

  /// The same as one of the buttons above, for a system that has them in another place as well.
  func press(_ name: String) { channel.invokeMethod(name, arguments: nil) }

  private func show(_ playing: [String: Any]) {
    if let other = playing["title"] as? [String: Any] {
      title = describe(other)
    }
    let isMoving = playing["isMoving"] as! Bool, canSeek = playing["canSeek"] as! Bool
    let speed = playing["speed"] as! Double
    // From here on the system counts by itself.
    center.nowPlayingInfo = title.merging([
      MPNowPlayingInfoPropertyElapsedPlaybackTime: seconds(playing["position"]),
      MPNowPlayingInfoPropertyPlaybackRate: isMoving ? speed : 0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
    ]) { $1 }
    center.playbackState = playing["isPaused"] as! Bool ? .paused : .playing

    let isVideo = title[MPNowPlayingInfoPropertyMediaType] as? UInt == MPNowPlayingInfoMediaType.video.rawValue
    for command in [commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand, commands.stopCommand]
    {
      command.isEnabled = true
    }
    commands.nextTrackCommand.isEnabled = playing["hasNext"] as! Bool
    commands.previousTrackCommand.isEnabled = playing["hasPrevious"] as! Bool
    commands.changePlaybackPositionCommand.isEnabled = canSeek
    // Shown in the place of the two for the next and the last one, which songs need more.
    commands.skipForwardCommand.isEnabled = canSeek && isVideo
    commands.skipForwardCommand.preferredIntervals = [seconds(playing["skipForward"]) as NSNumber]
    commands.skipBackwardCommand.isEnabled = canSeek && isVideo
    commands.skipBackwardCommand.preferredIntervals = [seconds(playing["skipBack"]) as NSNumber]
  }

  private func describe(_ title: [String: Any]) -> [String: Any] {
    let isVideo = title["isVideo"] as! Bool
    var facts: [String: Any] = [
      MPMediaItemPropertyTitle: title["name"] as! String,
      MPNowPlayingInfoPropertyMediaType: (isVideo ? MPNowPlayingInfoMediaType.video : .audio).rawValue,
      MPNowPlayingInfoPropertyIsLiveStream: !(title["length"] is Int64),
    ]
    facts[MPMediaItemPropertyArtist] = title["detail"] as? String
    facts[MPMediaItemPropertyAlbumTitle] = title["album"] as? String
    if title["length"] is Int64 {
      facts[MPMediaItemPropertyPlaybackDuration] = seconds(title["length"])
    }
    if let file = title["picture"] as? FlutterStandardTypedData, let picture = Picture(data: file.data) {
      facts[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: picture.size) { _ in picture }
    }
    return facts
  }

  private func seconds(_ time: Any?) -> Double { Double(time as! Int64) / microseconds }

  /// Without a title and without anything to press, the app is not there at all.
  private func clear() {
    guard !title.isEmpty else { return }

    title = [:]
    center.nowPlayingInfo = nil
    center.playbackState = .stopped
    for command in [
      commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand, commands.stopCommand,
      commands.nextTrackCommand, commands.previousTrackCommand, commands.changePlaybackPositionCommand,
      commands.skipForwardCommand, commands.skipBackwardCommand,
    ] {
      command.isEnabled = false
    }
  }

  private func listen() -> MPRemoteCommandCenter {
    let commands = MPRemoteCommandCenter.shared()
    for (command, name) in [
      (commands.playCommand, "play"), (commands.pauseCommand, "pause"), (commands.togglePlayPauseCommand, "playPause"),
      (commands.stopCommand, "stop"), (commands.nextTrackCommand, "next"), (commands.previousTrackCommand, "previous"),
    ] {
      pass(command, as: name) { _ in nil }
    }
    pass(commands.changePlaybackPositionCommand, as: "seek") {
      Int64(($0 as! MPChangePlaybackPositionCommandEvent).positionTime * microseconds)
    }
    pass(commands.skipForwardCommand, as: "skip") {
      Int64(($0 as! MPSkipIntervalCommandEvent).interval * microseconds)
    }
    pass(commands.skipBackwardCommand, as: "skip") {
      Int64(-($0 as! MPSkipIntervalCommandEvent).interval * microseconds)
    }
    return commands
  }

  /// Nobody says on which thread the system asks.
  private func pass(_ command: MPRemoteCommand, as name: String, value: @escaping (MPRemoteCommandEvent) -> Int64?) {
    let target = command.addTarget { [channel] event in
      let value = value(event)
      DispatchQueue.main.async { channel.invokeMethod(name, arguments: value) }
      return .success
    }
    targets.append((command, target))
  }
}
