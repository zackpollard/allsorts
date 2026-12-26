import AVFoundation
import UIKit

/// How often it is looked whether there still is a picture.
private let watchInterval: TimeInterval = 1
/// A server that has a file answers sooner. For a piece that it has to make first it may take longer.
private let filePatience: TimeInterval = 10
/// With this much of a video there has to be a picture. Each piece of a list begins with a whole one. In a file the
/// last whole one can be far before the place that was asked for, and AVPlayer does not say how much has come from there.
private let enoughOfList: TimeInterval = 2
private let enoughOfFile: TimeInterval = 20
/// The sound and the picture of a video seldom end together.
private let lastBit: TimeInterval = 1
/// Sound often goes on after the last picture. Nobody can say of a list of pieces how long the picture in it is.
private let longestTail: TimeInterval = 60

/// What the app wants to be played, as in `VideoPlayer.open` in Dart.
struct Wish {
  let address: URL
  let agent: String
  let isGrowing: Bool
  let hasPicture: Bool
  let hasSound: Bool
  let frameRate: Double?

  /// Rather than a list of pieces.
  var isFile: Bool { address.pathExtension != "m3u8" }
}

/// A song that began by itself at the very end of the last one, with the player that both share.
struct Successor {
  let address: URL
  let item: AVPlayerItem
  let player: AVPlayer
}

/// Plays one video with AVPlayer. All of it is for the main thread, as the system wants it.
final class Video {
  /// What waits for the player gets nil once it is there.
  typealias Answer = (Failure?) -> Void

  /// Nil for music, which goes on out of sight. With a picture AVPlayer pauses there by itself.
  let layer: AVPlayerLayer?

  /// Gets "play" or "pause" when somebody has pressed that in the small window, which only knows the player.
  var onPress: ((String) -> Void)?

  private let wish: Wish
  private let tell: (String, [String: Any]) -> Void
  private let player: AVPlayer
  private let item: AVPlayerItem
  /// Whether it began before anyone opened it.
  private let isUnderWay: Bool
  private var next: (address: URL, item: AVPlayerItem, volume: Float)?
  private var observations: [NSKeyValueObservation] = []
  private var observers: [NSObjectProtocol] = []
  private var clock: Timer?
  private var pictureWatch: Watch
  private var fileWatch = Watch(patience: filePatience)
  private var lastReceived: Int64 = 0
  /// Where it was last sent to.
  private var place = CMTime.zero
  private var preparing: Answer?
  private var jumps: [Answer] = []
  private var jumpCount = 0
  private var isWanted = false
  private var isEndTold = false
  private var hasMoved = false
  private var speed: Float = 1

  init(
    _ wish: Wish, after predecessor: Successor?, inPlaceOf frozen: Video?,
    tell: @escaping (String, [String: Any]) -> Void
  ) {
    self.wish = wish
    self.tell = tell
    isUnderWay = predecessor != nil
    player = predecessor?.player ?? frozen?.player ?? (wish.hasPicture ? AVPlayer() : AVQueuePlayer())
    player.actionAtItemEnd = .pause
    item = predecessor?.item ?? Self.makeItem(wish.address, agent: wish.agent)
    layer = wish.hasPicture ? frozen?.layer ?? AVPlayerLayer(player: player) : nil
    pictureWatch = Watch(frameRate: wish.frameRate)
    // The app has a say in all of this itself: which sound it is, when the screen stays on, and what lies over the picture,
    // which another screen would not get.
    player.appliesMediaSelectionCriteriaAutomatically = false
    player.preventsDisplaySleepDuringVideoPlayback = false
    player.allowsExternalPlayback = false
    player.isMuted = isSilent
  }

  private static func makeItem(_ address: URL, agent: String) -> AVPlayerItem {
    let asset = AVURLAsset(url: address, options: sign(as: agent))
    let item = AVPlayerItem(asset: asset, automaticallyLoadedAssetKeys: [])
    // Keeps the pitch at any speed, and is made for words.
    item.audioTimePitchAlgorithm = .timeDomain
    return item
  }

  /// The server goes by this name to tell who fetches a video from who asks for its list, and makes it twice for two.
  private static func sign(as agent: String) -> [String: Any] {
    guard #available(iOS 16, tvOS 16, *) else { return ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": agent]] }

    return [AVURLAssetHTTPUserAgentKey: agent]
  }

  func prepare(from milliseconds: Int, _ answer: @escaping Answer) {
    preparing = answer
    place = CMTime(value: CMTimeValue(milliseconds), timescale: 1000)
    observe()
    // Left alone, AVPlayer begins near the end of what is still growing. Told so before it has anything, it never shows
    // another place.
    if wish.isGrowing || milliseconds > 0 {
      item.seek(to: place, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
    }
    isUnderWay ? settle() : player.replaceCurrentItem(with: item)
  }

  /// Has a song begin by itself at the very end of this one. Nil takes that back.
  func expect(_ address: URL?, volume: Float) {
    guard let queue = player as? AVQueuePlayer else { return }

    if let next, next.address == address {
      // What has been fetched of it by now is still good.
      self.next?.volume = volume
      return
    }

    if let next {
      queue.remove(next.item)
    }
    next = address.map { ($0, Self.makeItem($0, agent: wish.agent), volume) }
    if let next {
      queue.insert(next.item, after: item)
    }
    queue.actionAtItemEnd = next == nil ? .pause : .advance
  }

  private func observe() {
    observations = [
      item.observe(\.status) { [unowned self] _, _ in
        settle()
        askForPicture()
      },
      item.observe(\.tracks) { [unowned self] _, _ in settle() },
      item.observe(\.presentationSize) { [unowned self] item, _ in tellSize(item.presentationSize) },
      item.observe(\.isPlaybackBufferEmpty) { [unowned self] item, _ in
        // By itself AVPlayer waits until it has several pieces, and a channel makes them no faster than they are watched.
        if wish.isGrowing, isWanted, !item.isPlaybackBufferEmpty {
          player.playImmediately(atRate: speed)
        }
      },
    ]
    if let layer {
      observations.append(layer.observe(\.isReadyForDisplay) { [unowned self] _, _ in settle() })
    }
    let center = NotificationCenter.default
    observers = [
      center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) {
        [weak self] _ in self?.tellEnd()
      },
      center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) {
        [weak self] note in
        self?.fail(Failure(note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error))
      },
      center.addObserver(forName: AVPlayer.rateDidChangeNotification, object: player, queue: .main) {
        [weak self] note in self?.hearRate(note.userInfo?[AVPlayer.rateDidChangeReasonKey] as? AVPlayer.RateDidChangeReason)
      },
    ]
    clock = Timer.scheduledTimer(withTimeInterval: watchInterval, repeats: true) { [unowned self] _ in
      checkFile()
      checkPicture()
    }
  }

  /// Whatever the app wants it says before it asks the player for that.
  private func hearRate(_ reason: AVPlayer.RateDidChangeReason?) {
    let isMoving = player.rate != 0
    if reason == .setRateCalled, layer != nil, preparing == nil, isMoving != isWanted, !isEndTold {
      onPress?(isMoving ? "play" : "pause")
    }
  }

  /// With as little as there is. It is up to AVPlayer again when that runs out.
  func play() {
    isWanted = true
    player.playImmediately(atRate: speed)
  }

  func pause() {
    isWanted = false
    player.pause()
    askForPicture()
  }

  func seek(to milliseconds: Int, _ answer: @escaping Answer) {
    guard item.status == .readyToPlay else { return answer(Failure("It has failed before")) }

    jumps.append(answer)
    jumpCount += 1
    isEndTold = false
    let number = jumpCount
    place = CMTime(value: CMTimeValue(milliseconds), timescale: 1000)
    player.seek(to: place, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] isThere in
      // The last of several answers for all of them.
      guard let self, number == jumpCount else { return }

      // It gives up at once on a place far beyond what its list has. That list it reads again every few seconds.
      if !isThere {
        place = item.currentTime()
      }
      takeJumps().forEach { $0(isThere ? nil : Failure("AVPlayer did not go there")) }
    }
    askForPicture()
  }

  /// For whoever waits for a picture. While it rests, AVPlayer first gathers a minute of a video before it shows any of
  /// it, however long that takes. Asked before it is ready, it ends the app.
  private func askForPicture() {
    let isAwaited = layer != nil && (preparing != nil || !jumps.isEmpty)
    if isAwaited, item.status == .readyToPlay, player.status == .readyToPlay, player.rate == 0 {
      player.preroll(atRate: 1, completionHandler: nil)
    }
  }

  func setSpeed(_ speed: Float) {
    self.speed = speed
    if isWanted {
      player.playImmediately(atRate: speed)
    }
  }

  func setVolume(_ volume: Float) { player.volume = volume }

  private func findTracks(_ type: AVMediaType) -> [AVPlayerItemTrack] {
    item.tracks.filter { $0.assetTrack?.mediaType == type }
  }

  var soundCount: Int { findTracks(.audio).count }

  /// Returns false when this sound cannot be decoded.
  func chooseSound(_ ordinal: Int) -> Bool {
    let sounds = findTracks(.audio)
    guard sounds.indices.contains(ordinal), sounds[ordinal].assetTrack?.isDecodable == true else { return false }

    for (index, sound) in sounds.enumerated() {
      sound.isEnabled = index == ordinal
    }
    return true
  }

  var position: Int { Int(item.currentTime().seconds * 1000) }

  private var events: [AVPlayerItemAccessLogEvent] { item.accessLog()?.events ?? [] }

  /// In bytes.
  private var received: Int64 { events.map(\.numberOfBytesTransferred).filter { $0 > 0 }.reduce(0, +) }

  /// For how long that was on its way, in milliseconds. `transferDuration` only grows with each whole piece of a video.
  private var busy: Int? {
    let came = events.filter { $0.numberOfBytesTransferred > 0 }
    guard !came.isEmpty, came.allSatisfy({ $0.observedBitrate > 0 }) else { return nil }

    return Int(came.map { Double($0.numberOfBytesTransferred) * 8000 / $0.observedBitrate }.reduce(0, +))
  }

  func describe() -> [String: Any?] {
    let picture = findTracks(.video).first?.assetTrack?.formatDescriptions.first.map { $0 as! CMFormatDescription }
    let end = item.loadedTimeRanges.map(\.timeRangeValue).first { $0.containsTime(item.currentTime()) }?.end
    return [
      "hasPicture": layer?.isReadyForDisplay == true,
      "isChip": picture.map { Abilities.isOnChip($0.codec) },
      "isDolbyVision": picture?.isDolbyVision == true,
      "colours": picture?.colours,
      "dropped": events.map(\.numberOfDroppedVideoFrames).filter { $0 > 0 }.reduce(0, +),
      "received": received,
      "busy": busy,
      "buffered": end.map { Int(($0 - item.currentTime()).seconds * 1000) } ?? 0,
    ]
  }

  /// Stands still from now on, and tells nothing more. Its picture stays.
  func freeze() {
    clock?.invalidate()
    observations.removeAll()
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
    takeWaiting().forEach { $0(Failure("Closed")) }
    if layer != nil {
      player.pause()
    }
  }

  /// What goes on by itself.
  func close() -> Successor? {
    freeze()
    if isEndTold, let next {
      return Successor(address: next.address, item: next.item, player: player)
    }

    item.cancelPendingSeeks()
    player.cancelPendingPrerolls()
    item.asset.cancelLoading()
    (player as? AVQueuePlayer)?.removeAllItems()
    player.replaceCurrentItem(with: nil)
    layer?.player = nil
    layer?.removeFromSuperlayer()
    return nil
  }

  private func takeJumps() -> [Answer] {
    defer { jumps.removeAll() }
    return jumps
  }

  private func takeWaiting() -> [Answer] {
    defer { preparing = nil }
    return [preparing].compactMap { $0 } + takeJumps()
  }

  private func fail(_ failure: Failure) {
    let isPrepared = preparing == nil
    clock?.invalidate()
    observations.removeAll()
    player.pause()
    takeWaiting().forEach { $0(failure) }
    if isPrepared {
      tell("failed", ["reason": failure.reason, "isRefusal": failure.isRefusal])
    }
  }

  /// Answers who waits for the player to be ready, once it is and has a picture to show.
  private func settle() {
    if item.status == .failed {
      return fail(Failure(item.error))
    }

    guard preparing != nil, item.status == .readyToPlay else { return }

    if let loss = findLoss() {
      return fail(loss)
    }

    if layer?.isReadyForDisplay != false || isPastEnd {
      let answer = preparing
      preparing = nil
      answer?(nil)
    }
  }

  /// Nothing is shown there.
  private var isPastEnd: Bool { item.duration.isNumeric && place >= item.duration }

  /// AVPlayer plays what it can of a video, and says nothing about the rest. Sound that it has no name for is not even
  /// among the tracks.
  private func findLoss() -> Failure? {
    let tracks = item.tracks.compactMap(\.assetTrack)
    let isPictureLost = wish.hasPicture && !tracks.contains { $0.mediaType == .video && $0.isDecodable }
    let sounds = tracks.filter { $0.mediaType == .audio }
    let isSoundLost = (wish.hasSound || !sounds.isEmpty) && !sounds.contains(where: \.isDecodable)
    guard !tracks.isEmpty, isPictureLost || isSoundLost else { return nil }

    return Failure("AVPlayer cannot decode the \(isPictureLost ? "picture" : "sound")", isRefusal: true)
  }

  /// AVPlayer asks again and again for a file that has gone, and never says so.
  private func checkFile() {
    let isStarved = player.timeControlStatus == .waitingToPlayAtSpecifiedRate && item.isPlaybackBufferEmpty
    if fileWatch.isStuck(isDue: wish.isFile && isStarved, isThere: false) {
      fail(Failure("Nothing more comes from the server"))
    }
  }

  private func checkPicture() {
    guard let layer, UIApplication.shared.applicationState == .active else {
      _ = pictureWatch.isStuck(isDue: false, isThere: false)
      return
    }

    // Over a slow line the picture may still be on its way, and then nothing is wrong with the video.
    let enough = wish.isFile ? enoughOfFile : enoughOfList
    let isDue: Bool
    let isThere: Bool
    if preparing != nil {
      isThere = layer.isReadyForDisplay
      let rest = (item.duration - place).seconds - lastBit
      // A short rest is there sooner than what comes before the place, back to the last whole picture.
      let isArriving = received > lastReceived
      lastReceived = received
      isDue = item.loadedTimeRanges.contains {
        let loaded = ($0.timeRangeValue.end - place).seconds
        return loaded >= enough || (loaded >= rest && !isArriving)
      }
    } else {
      let played = (item.currentTime() - place).seconds
      let left = (item.duration - item.currentTime()).seconds
      isThere = findTracks(.video).contains { $0.currentVideoFrameRate > 0 }
      hasMoved = hasMoved || isThere
      isDue = player.timeControlStatus == .playing && played >= enough && (!hasMoved || !(left < longestTail))
    }
    if pictureWatch.isStuck(isDue: isDue, isThere: isThere) {
      fail(Failure("No picture came out of AVPlayer", isRefusal: true))
    }
  }

  private func tellSize(_ size: CGSize) {
    if size.width > 0, size.height > 0 {
      tell("picture", ["width": Double(size.width), "height": Double(size.height)])
    }
  }

  private func tellEnd() {
    if isWanted, !isEndTold {
      isEndTold = true
      if let next {
        player.volume = next.volume
      }
      tell("ended", [:])
    }
  }
}

extension CMFormatDescription {
  fileprivate var codec: CMVideoCodecType { CMFormatDescriptionGetMediaSubType(self) }

  /// By the name that Dolby has for it, or by what it adds to a picture for other screens.
  fileprivate var isDolbyVision: Bool {
    let atoms =
      CMFormatDescriptionGetExtension(self, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms)
      as? [String: Any] ?? [:]
    return codec == kCMVideoCodecType_DolbyVisionHEVC || ["dvcC", "dvvC"].contains { atoms[$0] != nil }
  }

  /// Nil for ordinary ones.
  fileprivate var colours: String? {
    let kind = CMFormatDescriptionGetExtension(self, extensionKey: kCMFormatDescriptionExtension_TransferFunction)
    switch kind as? NSString {
    case kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ: return "pq"
    case kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG: return "hlg"
    default: return nil
    }
  }
}
