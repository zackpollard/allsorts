import Foundation
import Security

/// Where the app keeps what it knows, sign-ins included. No backup takes that along. Moving to a new device may still copy
/// it, so the folder has a name that only this device knows, and what was made on another one is thrown away. Files can be
/// read from when someone first unlocked the device after its start, as iOS has it for every app.
enum Folders {
  #if DEVELOPMENT
    /// Whether the app was opened with `-apart`, for a test that runs by itself on somebody's own device. It then has a
    /// place of its own, and whoever signed in and what they chose is out of its reach.
    static let isApart = ProcessInfo.processInfo.arguments.contains("-apart")
  #endif

  static func find() throws -> (data: URL, cache: URL) {
    let files = FileManager.default
    #if DEVELOPMENT
      let apart = files.temporaryDirectory.appendingPathComponent("apart")
      if isApart {
        try files.createDirectory(at: apart, withIntermediateDirectories: true)
        return (apart, apart)
      }

      // The test is over once somebody opens the app themselves.
      try? files.removeItem(at: apart)
    #endif
    let everything = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent("devices")
    try files.createDirectory(at: everything, withIntermediateDirectories: true)
    let known = try files.contentsOfDirectory(atPath: everything.path)
    let here = try findName() ?? known.first ?? UUID().uuidString
    for name in known where name != here {
      try files.removeItem(at: everything.appendingPathComponent(name))
    }
    var own = everything.appendingPathComponent(here)
    try files.createDirectory(at: own, withIntermediateDirectories: true)
    var wishes = URLResourceValues()
    wishes.isExcludedFromBackup = true
    try own.setResourceValues(wishes)
    let cache = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    return (own, cache)
  }

  /// Made once and kept in the keychain, for this device only. `identifierForVendor` would do for an app from Apple's shop.
  /// Of others, which are signed and installed again every week, Apple says that it may change. Nil where the app was
  /// signed in a way that gives it no keychain.
  private static func findName() throws -> String? {
    let place: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "devices", kSecAttrAccount: "here"]
    var found: CFTypeRef?
    var status = SecItemCopyMatching(place.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
    if let name = found as? Data {
      return String(decoding: name, as: UTF8.self)
    }

    let name = UUID().uuidString
    if status == errSecItemNotFound {
      let content: [CFString: Any] = [
        kSecValueData: Data(name.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      ]
      status = SecItemAdd(place.merging(content) { $1 } as CFDictionary, nil)
    }
    switch status {
    case errSecSuccess: return name
    case errSecMissingEntitlement: return nil
    default: throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
  }
}
