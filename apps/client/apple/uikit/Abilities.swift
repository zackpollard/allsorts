import AVFoundation
import Flutter
import VideoToolbox

/// What the device can play, for `lib/platform/shared/apple_capabilities.dart`. The names are the server's.
final class Abilities {
  private let channel: FlutterMethodChannel
  private var observer: NSObjectProtocol?

  init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "client/abilities", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch (call.method, call.arguments) {
      case ("describe", let types as [String]):
        result(Self.describe(types))
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    observer = NotificationCenter.default.addObserver(
      forName: AVPlayer.eligibleForHDRPlaybackDidChangeNotification, object: nil, queue: .main
    ) { [unowned self] _ in channel.invokeMethod("changed", arguments: nil) }
  }

  deinit {
    observer.map(NotificationCenter.default.removeObserver)
  }

  private static func describe(_ types: [String]) -> [String: [String]] {
    let chips = ["hevc": kCMVideoCodecType_HEVC, "av1": kCMVideoCodecType_AV1]
    return [
      "plays": types.filter(AVURLAsset.isPlayableExtendedMIMEType),
      "chips": chips.filter { isOnChip($0.value) }.map(\.key),
      "hdr": findHdr(),
    ]
  }

  /// The kinds of HDR that this screen, or the one it is connected to, shows as they are.
  static func findHdr() -> [String] {
    guard AVPlayer.eligibleForHDRPlayback else { return [] }

    let modes = AVPlayer.availableHDRModes
    let known: [(AVPlayer.HDRMode, String)] = [(.dolbyVision, "DOVI"), (.hdr10, "HDR10"), (.hlg, "HLG")]
    return known.filter { modes.contains($0.0) }.map(\.1)
  }

  static func isOnChip(_ codec: CMVideoCodecType) -> Bool {
    #if targetEnvironment(simulator)
      // The Mac decodes for it, and does not say how.
      return codec == kCMVideoCodecType_HEVC || codec == kCMVideoCodecType_H264
    #else
      return VTIsHardwareDecodeSupported(codec)
    #endif
  }
}
