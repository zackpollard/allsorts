import Flutter
import UIKit

/// Fills the window with the app. That is see-through, so that the picture of a video can lie below it.
final class AppController: UIViewController {
  private let flutter = FlutterViewController()
  private let device: Device
  private let surroundings: Surroundings
  private let picture = PictureView()
  private let videos: Videos
  /// They only listen to the app.
  private let helpers: [AnyObject]
  private var pictureChooser: PictureChooser?

  init(isComingBack: Bool) {
    let messenger = flutter.binaryMessenger
    device = Device(messenger, isComingBack: isComingBack)
    surroundings = Surroundings(messenger)
    videos = Videos(messenger, picture: picture)
    var helpers: [AnyObject] = [
      Abilities(messenger), Sound(messenger), MediaControls(messenger), CastSearch(messenger), WayOut(messenger),
    ]
    #if DEVELOPMENT
      helpers.append(Development(messenger))
    #endif
    self.helpers = helpers
    super.init(nibName: nil, bundle: nil)
    Titles.shared.listen(to: messenger)
    pictureChooser = PictureChooser(messenger) { [weak self] in self }
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor(named: "Background")
    flutter.isViewOpaque = false
    flutter.view.backgroundColor = .clear
    addChild(flutter)
    for layer in [picture, flutter.view!] {
      layer.frame = view.bounds
      layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      view.addSubview(layer)
    }
    flutter.didMove(toParent: self)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    surroundings.windowButtons = findWindowButtons()
  }

  /// The corner at the top that belongs to the buttons of the window, as on an iPad. The system only says how far things
  /// have to go aside for them, or down.
  private func findWindowButtons() -> CGRect? {
    guard #available(iOS 26, *) else { return nil }

    let edges = view.edgeInsets(for: .safeArea())
    let beside = view.edgeInsets(for: .safeArea(cornerAdaptation: .horizontal))
    let below = view.edgeInsets(for: .safeArea(cornerAdaptation: .vertical))
    if beside.left > edges.left {
      return CGRect(x: 0, y: 0, width: beside.left, height: below.top)
    }

    return beside.right > edges.right
      ? CGRect(x: view.bounds.width - beside.right, y: 0, width: beside.right, height: below.top) : nil
  }

  // What the app says about the bars of the system.
  override var childForStatusBarStyle: UIViewController? { flutter }
  override var childForStatusBarHidden: UIViewController? { flutter }
  override var childForHomeIndicatorAutoHidden: UIViewController? { flutter }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { flutter.supportedInterfaceOrientations }
}
