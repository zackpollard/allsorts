import UIKit

/// Where the app keeps what it knows, sign-ins included. No backup takes that along. Moving to a new device may still copy
/// it, so the folder has the name that iOS gave the app on this device alone, and what was made on another one is thrown
/// away. Files can be read from when someone first unlocked the device after its start, as iOS has it for every app.
enum Folders {
  static func find() throws -> (data: URL, cache: URL) {
    // Only missing until then.
    guard let here = UIDevice.current.identifierForVendor?.uuidString else {
      throw CocoaError(.fileReadNoPermission)
    }

    let files = FileManager.default
    let everything = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent("devices")
    var own = everything.appendingPathComponent(here)
    try files.createDirectory(at: own, withIntermediateDirectories: true)
    for folder in try files.contentsOfDirectory(at: everything, includingPropertiesForKeys: nil)
    where folder.lastPathComponent != here {
      try files.removeItem(at: folder)
    }
    var wishes = URLResourceValues()
    wishes.isExcludedFromBackup = true
    try own.setResourceValues(wishes)
    let cache = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    return (own, cache)
  }
}
