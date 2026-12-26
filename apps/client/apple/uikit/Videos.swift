import Flutter
import UIKit

/// How long a song that began by itself waits for someone to open it. The app may have to ask the server first.
private let successorPatience: TimeInterval = 5

/// The videos of the app, each by a number that the app gives it. The names are those of
/// `lib/platform/shared/system_player.dart`.
final class Videos {
  private let channel: FlutterMethodChannel
  private let picture: PictureView
  private var videos: [Int: Video] = [:]
  private var last: Int?
  private var successor: Successor?
  /// Its last picture stays in the small window, which would go away without one. The next one takes over what shows it.
  private var frozen: Video?
  private let overtime = Overtime()
  /// Whether that window is there, and stays.
  var needsPicture: () -> Bool = { false }
  /// Somebody has pressed a button that iOS has for a video itself. The app has to know, and decides what comes of it.
  var onPress: ((String) -> Void)?

  init(_ messenger: FlutterBinaryMessenger, picture: PictureView) {
    self.picture = picture
    channel = FlutterMethodChannel(name: "client/video", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] call, result in
      answer(call.method, call.arguments as? [String: Any] ?? [:], result)
    }
  }

  private func answer(_ method: String, _ about: [String: Any], _ result: @escaping FlutterResult) {
    if method == "place" {
      let part = (about["part"] as? [Double]).map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
      picture.place(
        CGSize(width: about["width"] as! Double, height: about["height"] as! Double), shape: about["shape"] as! String,
        part: part)
      return result(nil)
    }

    if method == "rest" {
      drop(successor)
      return result(nil)
    }

    if method == "expect" {
      let address = (about["uri"] as? String).flatMap { URL(string: $0) }
      if address == nil {
        drop(successor)
      }
      last.flatMap { videos[$0] }?.expect(address, volume: Float(about["volume"] as? Double ?? 1))
      return result(nil)
    }

    let id = about["id"] as! Int
    if method == "open" {
      return result(open(id, about))
    }

    guard let video = videos[id] else { return result(Self.failure(Failure("This video is closed"))) }

    let finish: Video.Answer = { result($0.map(Self.failure)) }
    switch method {
    case "prepare":
      video.prepare(from: about["start"] as! Int, finish)
    case "seek":
      video.seek(to: about["to"] as! Int, finish)
    case "play":
      video.play()
      result(nil)
    case "pause":
      video.pause()
      result(nil)
    case "getPosition":
      result(video.position)
    case "setSpeed":
      video.setSpeed(Float(about["speed"] as! Double))
      result(true)
    case "setVolume":
      video.setVolume(Float(about["volume"] as! Double))
      result(nil)
    case "countSounds":
      result(video.soundCount)
    case "chooseSound":
      result(video.chooseSound(about["ordinal"] as! Int))
    case "describe":
      result(describe(video))
    case "close":
      let end = describe(video)
      videos[id] = nil
      needsPicture() && video.layer != nil ? freeze(video) : keep(video.close())
      result(end)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func open(_ id: Int, _ about: [String: Any]) -> FlutterError? {
    guard let address = URL(string: about["uri"] as! String) else { return Self.failure(Failure("This is no address")) }

    let wish = Wish(
      address: address, agent: about["agent"] as! String, isGrowing: about["isGrowing"] as! Bool,
      hasPicture: about["hasPicture"] as! Bool, hasSound: about["hasSound"] as! Bool,
      frameRate: about["frameRate"] as? Double)
    // A very short one may be over by now, and then it begins anew.
    if let song = successor, song.address != address || song.player.currentItem !== song.item {
      drop(song)
    }
    let video = Video(wish, after: successor, inPlaceOf: wish.hasPicture ? frozen : nil) { [unowned self] what, about in
      channel.invokeMethod(what, arguments: about.merging(["id": id]) { $1 })
    }
    video.onPress = { [unowned self] in onPress?($0) }
    successor = nil
    videos[id] = video
    last = id
    picture.show(video.layer)
    if video.layer === frozen?.layer {
      frozen = nil
    }
    letGo()
    return nil
  }

  /// Nothing plays now, and that is when iOS stops an app that nobody sees. It gives new time after each video.
  private func freeze(_ video: Video) {
    letGo()
    video.freeze()
    frozen = video
    overtime.renew()
    overtime.take()
  }

  /// The small window has its next video, or is gone.
  func letGo() {
    _ = frozen?.close()
    frozen = nil
    overtime.giveBack()
  }

  private func keep(_ song: Successor?) {
    guard let song else { return }

    successor = song
    DispatchQueue.main.asyncAfter(deadline: .now() + successorPatience) { [weak self] in self?.drop(song) }
  }

  /// Nobody wanted it after all.
  private func drop(_ song: Successor?) {
    if let song, song.item === successor?.item {
      song.player.replaceCurrentItem(with: nil)
      successor = nil
    }
  }

  private func describe(_ video: Video) -> [String: Any?] {
    video.describe().merging([
      "screen": Abilities.findHdr(), "screenRate": Double(UIScreen.main.maximumFramesPerSecond),
    ]) { $1 }
  }

  private static func failure(_ failure: Failure) -> FlutterError {
    FlutterError(code: failure.isRefusal ? "refused" : "failed", message: failure.reason, details: nil)
  }
}
