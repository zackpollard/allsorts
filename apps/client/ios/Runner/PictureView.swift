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

  /// The same as `pictureArea` in `lib/picture_area.dart`, so that a device and the video on it turn in one go. It ends on
  /// whole points of the screen, never short of the hole. Until the picture is known it is drawn as large as all of this.
  private func place() {
    let scale = traitCollection.displayScale
    var area = bounds.size
    if size.width > 0, size.height > 0, shape != "stretch" {
      let (across, down) = (area.width / size.width, area.height / size.height)
      let zoom = shape == "fit" ? min(across, down) : max(across, down)
      area = CGSize(width: size.width * zoom, height: size.height * zoom)
    }
    let place = CGRect(
      x: (bounds.width - area.width) / 2 * scale, y: (bounds.height - area.height) / 2 * scale,
      width: area.width * scale, height: area.height * scale
    ).integral
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    picture?.frame = place.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
    CATransaction.commit()
  }
}
