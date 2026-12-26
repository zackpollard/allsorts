#if DEVELOPMENT
  import AVFoundation
  import Flutter
  import UIKit
  import os

  /// What only `lib/dev/this_device.dart` asks. The scripts that build the app leave all of this out of what everybody
  /// gets, and look for the name of this channel to make sure of it.
  final class Development {
    private let channel: FlutterMethodChannel

    init(_ messenger: FlutterBinaryMessenger) {
      #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
      #endif
      // From before anything plays.
      try? AVAudioSession.sharedInstance().setCategory(.playback, options: soundOptions)
      channel = FlutterMethodChannel(name: "client/development", binaryMessenger: messenger)
      channel.setMethodCallHandler { [unowned self] call, result in
        switch call.method {
        case "describe":
          result(describe())
        // No app may do these two by itself. Only somebody's finger does.
        case "hide":
          UIApplication.shared.perform(NSSelectorFromString("suspend"))
          result(nil)
        case "close":
          exit(0)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

    private func describe() -> [String: Any] {
      let (process, session, screen) = (ProcessInfo.processInfo, AVAudioSession.sharedInstance(), UIScreen.main)
      var facts: [String: Any] = [
        "kind": UIDevice.current.model, "system": "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
        "isSilent": isSilent, "volume": Double(session.outputVolume), "othersPlay": session.isOtherAudioPlaying,
        "heat": Self.name(process.thermalState), "savesPower": process.isLowPowerModeEnabled,
        "memoryMb": findMemory() >> 20,
        "memoryLeftMb": os_proc_available_memory() >> 20, "screenRate": screen.maximumFramesPerSecond,
        "mayForget": Self.isSimulated,
      ]
      #if os(iOS)
        facts["battery"] = Int((UIDevice.current.batteryLevel * 100).rounded())
        facts["isApart"] = Folders.isApart
        facts["mayForget"] = Folders.isApart || Self.isSimulated
      #endif
      if #available(iOS 16, tvOS 16, *) {
        // How much brighter than white anything may be, now and at most. More than 1 while HDR is shown.
        facts["headroom"] = Double(screen.currentEDRHeadroom)
        facts["mostHeadroom"] = Double(screen.potentialEDRHeadroom)
      }
      return facts
    }

    #if targetEnvironment(simulator)
      private static let isSimulated = true
    #else
      private static let isSimulated = false
    #endif

    /// What iOS counts when it ends apps that take too much.
    private func findMemory() -> UInt64 {
      var facts = task_vm_info_data_t()
      var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: facts) / MemoryLayout<natural_t>.size)
      let answer = withUnsafeMutablePointer(to: &facts) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
      }
      return answer == KERN_SUCCESS ? facts.phys_footprint : 0
    }

    private static func name(_ heat: ProcessInfo.ThermalState) -> String {
      switch heat {
      case .nominal: return "nominal"
      case .fair: return "fair"
      case .serious: return "serious"
      case .critical: return "critical"
      @unknown default: return "unknown"
      }
    }
  }
#endif
