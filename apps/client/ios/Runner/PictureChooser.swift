import Flutter
import PhotosUI
import UniformTypeIdentifiers

/// Nobody sees what is lost by this, and it is a tenth of a file that keeps every pixel.
private let quality = 0.9
private let bytesPerPixel = 4

/// One picture of whoever holds the device, which they choose with what iOS has for that. The app sees that one and no
/// other, so it needs no permission. The names are those of `lib/platform/shared/host_picture_chooser.dart`.
final class PictureChooser: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
  private let channel: FlutterMethodChannel
  private let findPage: () -> UIViewController?
  /// Who waits for the picture.
  private var asker: FlutterResult?

  init(_ messenger: FlutterBinaryMessenger, findPage: @escaping () -> UIViewController?) {
    channel = FlutterMethodChannel(name: "client/chooser", binaryMessenger: messenger)
    self.findPage = findPage
    super.init()
    channel.setMethodCallHandler { [unowned self] call, result in answer(call, result) }
  }

  private func answer(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch (call.method, call.arguments) {
    case ("choose", _):
      choose(result)
    case ("pack", let picture as [String: Any]):
      guard let pixels = picture["pixels"] as? FlutterStandardTypedData, let side = picture["side"] as? Int else {
        return result(failure("This is no picture"))
      }

      result(answer(with: pack(pixels.data, side: side), or: "The picture could not be written"))
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func choose(_ result: @escaping FlutterResult) {
    guard let page = findPage() else { return result(failure("There is no page")) }

    finish(with: nil)
    asker = result
    var wish = PHPickerConfiguration()
    wish.filter = .images
    // Whatever the camera keeps, the app gets a file that it can read.
    wish.preferredAssetRepresentationMode = .compatible
    let picker = PHPickerViewController(configuration: wish)
    picker.delegate = self
    picker.presentationController?.delegate = self
    page.present(picker, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let picture = results.first?.itemProvider else { return finish(with: nil) }

    // It may lie in the cloud, and come from there first.
    picture.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [self] file, error in
      let reason = error?.localizedDescription ?? "There is no such picture any more"
      DispatchQueue.main.async { [self] in finish(with: answer(with: file, or: reason)) }
    }
  }

  /// Somebody pulled it down.
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(with: nil)
  }

  private func finish(with answer: Any?) {
    asker?(answer)
    asker = nil
  }

  private func pack(_ pixels: Data, side: Int) -> Data? {
    guard let source = CGDataProvider(data: pixels as CFData),
      let picture = CGImage(
        width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8 * bytesPerPixel,
        bytesPerRow: bytesPerPixel * side, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: source, decode: nil,
        shouldInterpolate: false, intent: .defaultIntent)
    else { return nil }

    return UIImage(cgImage: picture).jpegData(compressionQuality: quality)
  }

  private func answer(with file: Data?, or reason: String) -> Any {
    guard let file else { return failure(reason) }

    return FlutterStandardTypedData(bytes: file)
  }

  private func failure(_ message: String) -> FlutterError {
    FlutterError(code: "chooser", message: message, details: nil)
  }
}
