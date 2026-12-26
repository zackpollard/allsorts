import Flutter
import UIKit

/// The program in Dart, and what answers all that it asks before there is a window.
final class Program {
  let engine: FlutterEngine
  let surroundings: Surroundings
  let screenCare: ScreenCare
  /// They only listen to it.
  private let helpers: [AnyObject]

  var messenger: FlutterBinaryMessenger { engine.binaryMessenger }

  /// It is told what kind of device this is.
  init(isComingBack: Bool) {
    engine = FlutterEngine(name: "app")
    let kind = UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
    engine.run(withEntrypoint: nil, libraryURI: nil, initialRoute: nil, entrypointArgs: [kind])
    let messenger = engine.binaryMessenger
    surroundings = Surroundings(messenger)
    screenCare = ScreenCare(messenger)
    helpers = [Device(messenger, isComingBack: isComingBack), Abilities(messenger), WayOut(messenger)]
    Titles.shared.listen(to: messenger)
  }
}
