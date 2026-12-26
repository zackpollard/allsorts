import AVFoundation
import UIKit

/// The picture of a video, below the app, which leaves a hole for it.
final class PictureView: UIView {
  /// Of the video that was opened last, if it has a picture.
  private(set) var picture: AVPlayerLayer?
  /// Hears of each one, and of none.
  var onShow: ((AVPlayerLayer?) -> Void)?
  private var size = CGSize.zero
  private var shape = "fit"
  /// Where the app has room for it. Null while that is the whole screen.
  private var part: CGRect?

  func show(_ next: AVPlayerLayer?) {
    if next !== picture {
      picture?.removeFromSuperlayer()
    }
    picture = next
    if let next {
      // The place has the shape of the picture already.
      next.videoGravity = .resize
      layer.addSublayer(next)
      place()
    }
    onShow?(next)
  }

  func place(_ size: CGSize, shape: String, part: CGRect?) {
    self.size = size
    self.shape = shape
    self.part = part
    place()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    place()
  }

  private func place() {
    let scale = traitCollection.displayScale
    let room = part ?? bounds
    let area = findPictureArea(size, in: room.size, at: room.origin, shape: shape, scale: scale)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    picture?.frame = area.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    CATransaction.commit()
  }
}
