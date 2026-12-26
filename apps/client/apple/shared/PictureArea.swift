import Foundation

#if canImport(CoreGraphics)
  import CoreGraphics
#endif

/// Where a picture goes in a [room] of so many points that begins at a [corner], each of them [scale] points of the screen
/// wide, centred. In points of the screen: it ends on whole ones, never short of the hole that the app leaves for it. The
/// same as `pictureArea` in `lib/picture_area.dart`, so that a window, or a device that is turned, and the video there
/// change in one go. Until the picture is known it is as large as the room.
func findPictureArea(
  _ picture: CGSize?, in room: CGSize, at corner: CGPoint = .zero, shape: String, scale: CGFloat
) -> CGRect {
  var area = room
  if let picture, picture.width > 0, picture.height > 0, shape != "stretch" {
    let (across, down) = (room.width / picture.width, room.height / picture.height)
    let zoom = shape == "fit" ? min(across, down) : max(across, down)
    area = CGSize(width: picture.width * zoom, height: picture.height * zoom)
  }
  return CGRect(
    x: (corner.x + (room.width - area.width) / 2) * scale, y: (corner.y + (room.height - area.height) / 2) * scale,
    width: area.width * scale, height: area.height * scale
  ).integral
}
