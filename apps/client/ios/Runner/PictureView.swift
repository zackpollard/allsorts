import AVFoundation
import UIKit

/// The picture of a video, below the app, which leaves a hole for it.
final class PictureView: UIView {
  /// Of the video that was opened last, if it has a picture.
  private var picture: AVPlayerLayer?
  private var size = CGSize.zero
  private var shape = "fit"

  func show(_ next: AVPlayerLayer?) {
    picture?.removeFromSuperlayer()
    picture = next
    if let next {
      // The place has the shape of the picture already.
      next.videoGravity = .resize
      layer.addSublayer(next)
      place()
    }
  }

  func place(_ size: CGSize, shape: String) {
    self.size = size
    self.shape = shape
    place()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    place()
  }

  private func place() {
    let scale = traitCollection.displayScale
    let area = findPictureArea(size, in: bounds.size, shape: shape, scale: scale)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    picture?.frame = area.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    CATransaction.commit()
  }
}
