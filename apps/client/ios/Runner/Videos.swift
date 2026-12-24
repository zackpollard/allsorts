import Flutter
import UIKit

/// The videos of the app, each by a number that the app gives it. The names are those of
/// `lib/platform/shared/system_player.dart`.
final class Videos {
  private let channel: FlutterMethodChannel
  private let picture: PictureView
  private var videos: [Int: Video] = [:]

  init(_ messenger: FlutterBinaryMessenger, picture: PictureView) {
    self.picture = picture
    channel = FlutterMethodChannel(name: "client/video", binaryMessenger: messenger)
    channel.setMethodCallHandler { [unowned self] call, result in
      answer(call.method, call.arguments as? [String: Any] ?? [:], result)
    }
  }

  private func answer(_ method: String, _ about: [String: Any], _ result: @escaping FlutterResult) {
    if method == "place" {
      picture.place(
        CGSize(width: about["width"] as! Double, height: about["height"] as! Double), shape: about["shape"] as! String)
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
      video.close()
      video.layer?.removeFromSuperlayer()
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
    let video = Video(wish) { [unowned self] what, about in
      channel.invokeMethod(what, arguments: about.merging(["id": id]) { $1 })
    }
    videos[id] = video
    picture.show(video.layer)
    return nil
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
