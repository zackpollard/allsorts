import AVFoundation

/// A build for development makes no sound, wherever it runs, and no simulated device does: it would be heard in the room
/// where the Mac is. This is the one place that decides so.
#if DEVELOPMENT || targetEnvironment(simulator)
  let isSilent = true
#else
  let isSilent = false
#endif

/// On somebody's own device it leaves alone what other apps play. A simulated one has no others, and iOS only shows the
/// title on the lock screen of an app that does not share.
#if DEVELOPMENT && !targetEnvironment(simulator)
  let soundOptions: AVAudioSession.CategoryOptions = .mixWithOthers
#else
  let soundOptions: AVAudioSession.CategoryOptions = []
#endif
