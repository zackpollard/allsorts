import AVFoundation

/// Why a video does not play. A refusal is about the video itself, so that another version of it may do.
struct Failure: Error {
  /// The server hands out whole files only, which AVPlayer does not want. Of a list it gets whole pieces.
  private static let refusals: Set<AVError.Code> = [
    .serverIncorrectlyConfigured, .fileFormatNotRecognized, .fileFailedToParse, .failedToParse, .failedToLoadMediaData,
    .undecodableMediaData, .decodeFailed, .decoderNotFound, .incompatibleAsset, .operationNotSupportedForAsset,
    .formatUnsupported, .noCompatibleAlternatesForExternalDisplay,
  ]

  let reason: String
  let isRefusal: Bool

  init(_ reason: String, isRefusal: Bool = false) {
    self.reason = reason
    self.isRefusal = isRefusal
  }

  /// What AVPlayer says is mostly what became of it, and the reasons lie below.
  init(_ error: Error?) {
    let causes = Array(sequence(first: error as NSError?) { $0?.userInfo[NSUnderlyingErrorKey] as? NSError }).compactMap { $0 }
    let isLost = causes.contains { $0.domain == NSURLErrorDomain }
    let isRefused = causes.contains { cause in
      cause.domain == AVFoundationErrorDomain && AVError.Code(rawValue: cause.code).map(Self.refusals.contains) == true
    }
    self.init(
      causes.map { "\($0.domain) \($0.code): \($0.localizedDescription)" }.joined(separator: ", "),
      isRefusal: isRefused && !isLost)
  }
}
