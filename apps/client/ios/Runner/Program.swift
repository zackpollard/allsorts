import Flutter
import UIKit

/// The program in Dart, and what answers all that it asks before there is a window, or without one.
final class Program {
  /// The one that runs, if any does.
  private(set) static weak var current: Program?

  let engine: FlutterEngine
  let surroundings: Surroundings
  let screenCare: ScreenCare
  /// They only listen to it.
  private let helpers: [AnyObject]

  var messenger: FlutterBinaryMessenger { engine.binaryMessenger }

  /// Begins at [entry] of `lib/main_ios.dart`, or else at `main`. It is told what kind of device this is.
  init(entry: String? = nil, isComingBack: Bool = false) {
    engine = FlutterEngine(name: entry ?? "app")
    let kind = UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
    engine.run(withEntrypoint: entry, libraryURI: nil, initialRoute: nil, entrypointArgs: [kind])
    let messenger = engine.binaryMessenger
    surroundings = Surroundings(messenger)
    screenCare = ScreenCare(messenger)
    helpers = [Device(messenger, isComingBack: isComingBack), Abilities(messenger), WayOut(messenger)]
    Titles.shared.listen(to: messenger)
    Self.current = self
  }

  /// It writes everything down as it goes, so it may end at any moment, as it does when iOS ends the app.
  func end() { engine.destroyContext() }
}
