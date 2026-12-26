import Foundation
import dnssd

/// No home has more. Somebody who makes them up must not keep the system busy.
private let mostServices = 200
/// When the system does not let the app look, it says so sooner than that. It says so as well when it has only just begun
/// to ask the owner of the device, and by then the question is on the screen.
private let settleTime: TimeInterval = 1
private let retryPause: TimeInterval = 5
/// Whatever is asked with it stays on this device, and so does what is offered.
let onlyHere = UInt32.max

/// What somebody offers, as far as is known by now.
struct Offer: Equatable {
  /// In numbers. One that only counts in a single network names that too, as in `fe80::1%en0`.
  var addresses: [String] = []
  var port = 0
  var texts: [String: String] = [:]
}

/// Has the system look for services of one kind, such as `_http._tcp`, exactly as long as somebody keeps this. All of it
/// is for the main thread.
final class ServiceSearch {
  enum Report: Equatable {
    /// All that are there, in the order in which they were found. The first one says that the search has begun.
    case there([Offer])
    /// The owner of the device has said no. There is more as soon as they allow it.
    case refused
  }

  private let kind: String
  private let network: UInt32
  private let isAppInUse: () -> Bool
  private let tell: (Report) -> Void
  /// Who there is.
  private var names: Question?
  private var services: [Service] = []
  private var hasBegun = false
  private var isRefused = false

  /// Looks in every network, unless one is named. While the owner is being asked, no app is in use.
  init(
    for kind: String, in network: UInt32 = 0, isAppInUse: @escaping () -> Bool, tell: @escaping (Report) -> Void
  ) {
    self.kind = kind
    self.network = network
    self.isAppInUse = isAppInUse
    self.tell = tell
    begin()
  }

  private func begin() {
    let find: DNSServiceBrowseReply = { _, flags, network, error, name, kind, domain, me in
      let me = Unmanaged<ServiceSearch>.fromOpaque(me!).takeUnretainedValue()
      guard error == kDNSServiceErr_NoError, let name, let kind, let domain else { return me.fail(error) }

      me.note(
        Place(name: String(cString: name), kind: String(cString: kind), domain: String(cString: domain), network: network),
        isThere: isAdded(flags))
    }
    names = Line().flatMap { line in
      Question(on: line) {
        DNSServiceBrowse(&$0, $1, network, kind, nil, find, Unmanaged.passUnretained(self).toOpaque())
      }
    }
    guard let names else { return fail(DNSServiceErrorType(kDNSServiceErr_Unknown)) }

    later(settleTime) { [weak names] me in
      if let names, names === me.names {
        me.hasBegun = true
        me.report()
      }
    }
  }

  private func note(_ place: Place, isThere: Bool) {
    guard let names else { return }

    services.removeAll { $0.place == place }
    if isThere, services.count < mostServices {
      services.append(Service(place, on: names.line) { [weak self] in self?.report() })
    }
    report()
  }

  private func report() {
    let offers = services.map(\.offer).filter { !$0.addresses.isEmpty }
    hasBegun = hasBegun || !offers.isEmpty
    if hasBegun {
      isRefused = false
      tell(.there(offers))
    }
  }

  private func fail(_ error: DNSServiceErrorType) {
    // The system may be in the middle of answering one of them.
    let open = (names, services)
    DispatchQueue.main.async { withExtendedLifetime(open) {} }
    (names, services, hasBegun) = (nil, [], false)
    let isDenied = error == kDNSServiceErr_PolicyDenied
    if !isDenied {
      NSLog("The system does not look for \(kind): \(error)")
    }
    later(settleTime) { me in
      if !isDenied {
        me.tell(.there([]))
      } else if !me.isRefused, me.isAppInUse() {
        me.isRefused = true
        me.tell(.refused)
      }
    }
    later(retryPause) { $0.begin() }
  }

  private func later(_ delay: TimeInterval, _ work: @escaping (ServiceSearch) -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self.map(work) }
  }
}

/// A service is known by its name, once in each network.
private struct Place: Equatable {
  let name: String
  let kind: String
  let domain: String
  let network: UInt32
}

/// Asks where one service is and what it says about itself. These questions stay open, because the answers may change.
private final class Service {
  let place: Place
  private(set) var offer = Offer()
  private let line: Line
  private let change: () -> Void
  private var host = ""
  private var details: Question?
  private var numbers: Question?

  init(_ place: Place, on line: Line, change: @escaping () -> Void) {
    self.place = place
    self.line = line
    self.change = change
    let hear: DNSServiceResolveReply = { _, _, _, error, _, host, port, length, texts, me in
      guard error == kDNSServiceErr_NoError, let host else { return }

      let me = Unmanaged<Service>.fromOpaque(me!).takeUnretainedValue()
      me.offer.port = Int(UInt16(bigEndian: port))
      me.offer.texts = readTexts(UnsafeBufferPointer(start: texts, count: Int(length)))
      me.look(for: String(cString: host))
      me.change()
    }
    details = Question(on: line) {
      DNSServiceResolve(
        &$0, $1, place.network, place.name, place.kind, place.domain, hear, Unmanaged.passUnretained(self).toOpaque())
    }
  }

  private func look(for host: String) {
    guard host != self.host else { return }

    self.host = host
    offer.addresses = []
    let hear: DNSServiceGetAddrInfoReply = { _, flags, _, error, _, address, _, me in
      guard error == kDNSServiceErr_NoError, let numbers = address.flatMap(write) else { return }

      let me = Unmanaged<Service>.fromOpaque(me!).takeUnretainedValue()
      me.offer.addresses.removeAll { $0 == numbers }
      if isAdded(flags) {
        me.offer.addresses.append(numbers)
      }
      me.change()
    }
    numbers = Question(on: line) {
      DNSServiceGetAddrInfo(&$0, $1, place.network, 0, host, hear, Unmanaged.passUnretained(self).toOpaque())
    }
  }
}

/// The way to the part of the system that knows who is around. All questions share one, because an app may only have so
/// many.
private final class Line {
  let reference: DNSServiceRef

  init?() {
    var reference: DNSServiceRef?
    guard DNSServiceCreateConnection(&reference) == kDNSServiceErr_NoError, let reference else { return nil }

    self.reference = reference
    DNSServiceSetDispatchQueue(reference, .main)
  }

  deinit { DNSServiceRefDeallocate(reference) }
}

/// One question to the system. It stays open until nobody keeps this any more.
private final class Question {
  /// It has to be there for longer than this.
  let line: Line
  private var reference: DNSServiceRef?

  /// Nil when the system does not take it.
  init?(on line: Line, _ ask: (inout DNSServiceRef?, DNSServiceFlags) -> DNSServiceErrorType) {
    self.line = line
    reference = line.reference
    guard ask(&reference, DNSServiceFlags(kDNSServiceFlagsShareConnection)) == kDNSServiceErr_NoError else {
      reference = nil
      return nil
    }
  }

  deinit { reference.map(DNSServiceRefDeallocate) }
}

/// Rather than gone.
private func isAdded(_ flags: DNSServiceFlags) -> Bool { flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0 }

private func write(_ address: UnsafePointer<sockaddr>) -> String? {
  var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
  let isWritten = getnameinfo(
    address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST)
  return isWritten == 0 ? String(cString: text) : nil
}

/// Each of them has its length before it, as in RFC 6763. Of two with one name the first one counts, in whichever letters.
func readTexts(_ bytes: UnsafeBufferPointer<UInt8>) -> [String: String] {
  var texts: [String: String] = [:]
  var rest = bytes[...]
  while let length = rest.popFirst() {
    let words = rest.prefix(Int(length)).split(separator: UInt8(ascii: "="), maxSplits: 1, omittingEmptySubsequences: false)
      .map { String(decoding: $0, as: UTF8.self) }
    rest = rest.dropFirst(Int(length))
    if let name = words.first?.lowercased(), !name.isEmpty, texts[name] == nil {
      texts[name] = words.count > 1 ? words[1] : ""
    }
  }
  return texts
}
