import Foundation

#if canImport(dnssd)
  import dnssd
#endif

/// Of what is written in Swift, the rules that need neither a device nor anything that only Apple has. `tool/test_swift.sh`
/// runs this, and gives it the cases for `PictureArea.swift`, which are those of `picture_area_test.dart` as well.

private var failures = 0

private func expect<Value: Equatable>(_ name: String, _ found: Value, _ expected: Value) {
  if found != expected {
    failures += 1
    print("FAIL \(name): \(found) instead of \(expected)")
  }
}

private struct PictureCase: Decodable {
  let name: String
  let picture: [Double]
  let room: [Double]
  let shape: String
  let area: [Double]
}

private func testPictureArea(_ cases: [PictureCase]) {
  for about in cases {
    let found = findPictureArea(
      CGSize(width: about.picture[0], height: about.picture[1]),
      in: CGSize(width: about.room[0], height: about.room[1]), shape: about.shape, scale: 1)
    expect(about.name, [found.minX, found.minY, found.width, found.height].map(Double.init), about.area)
  }

  let phone = CGSize(width: 852, height: 393)
  expect(
    "a picture that would end between two points of the screen reaches the next one",
    findPictureArea(CGSize(width: 1920, height: 804), in: phone, shape: "fit", scale: 3),
    CGRect(x: 0, y: 54, width: 2556, height: 1071))
  expect(
    "a picture that nobody knows yet has the whole screen", findPictureArea(nil, in: phone, shape: "fit", scale: 3),
    CGRect(x: 0, y: 0, width: 2556, height: 1179))
  expect(
    "a picture in a part of the screen is in the middle of that",
    findPictureArea(
      CGSize(width: 1920, height: 960), in: CGSize(width: 390, height: 219), at: CGPoint(x: 0, y: 47), shape: "fit",
      scale: 3),
    CGRect(x: 0, y: 177, width: 1170, height: 585))
}

/// The second at which it gives up, looking once a second.
private func watch(_ sut: Watch, isThere: String, isDue: (Int) -> Bool = { _ in true }) -> Int? {
  var sut = sut
  return isThere.enumerated().first { second, mark in
    sut.isStuck(isDue: isDue(second), isThere: mark == "x", now: Date(timeIntervalSince1970: Double(second)))
  }?.offset
}

private func testWatch() {
  let film = Watch(frameRate: 23.976)
  expect("nothing is wrong while pictures come", watch(film, isThere: "--xxxxxxxxxx"), nil)
  expect("no picture is wrong after a while", watch(film, isThere: "----------"), 6)
  expect("no picture is wrong later on as well", watch(film, isThere: "-xxx----------"), 10)
  expect("one picture in between is enough", watch(film, isThere: "-----x-----x----"), nil)
  expect("none is missed while none should come", watch(film, isThere: "----------") { _ in false }, nil)
  expect("the wait begins once one should come", watch(film, isThere: "--------------") { $0 > 3 }, 10)
  expect("it begins anew after a rest", watch(film, isThere: "--------------") { $0 != 4 }, 11)
  let slides = String(repeating: "-", count: 40)
  expect("slides may take longer than a film", watch(Watch(frameRate: 0.1), isThere: slides), 30)
  expect("without a rate it is a film", watch(Watch(frameRate: nil), isThere: slides), 6)
  expect("a rate of nothing is none", watch(Watch(frameRate: 0), isThere: slides), 6)
  expect("a file has a wait of its own", watch(Watch(patience: 10), isThere: slides), 10)
}

#if canImport(dnssd)
  /// Until the search has said this last, or some time has passed. On the way there it says what it knows by then.
  private func listen(for report: ServiceSearch.Report, to reports: () -> [ServiceSearch.Report]) {
    let end = Date(timeIntervalSinceNow: 5)
    while reports().last != report, Date() < end {
      RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    }
  }

  /// Everything stays on this Mac, so nobody at home hears of it.
  private func testServiceSearch() {
    let kind = "_everyfin-test._tcp"
    var reports: [ServiceSearch.Report] = []
    var sut: ServiceSearch? = ServiceSearch(for: kind, in: onlyHere, isAppInUse: { true }) { reports.append($0) }
    listen(for: .there([])) { reports }
    expect("a search says that it has begun", reports, [.there([])])

    var line: DNSServiceRef?
    DNSServiceCreateConnection(&line)
    DNSServiceSetDispatchQueue(line, .main)
    let noAnswer: DNSServiceRegisterRecordReply = { _, _, _, _, _ in }
    var record: DNSRecordRef?
    let address: [UInt8] = [192, 0, 2, 7]
    DNSServiceRegisterRecord(
      line, &record, DNSServiceFlags(kDNSServiceFlagsUnique), onlyHere, "everyfin-test.local.",
      UInt16(kDNSServiceType_A), UInt16(kDNSServiceClass_IN), 4, address, 120, noAnswer, nil)
    let texts = Array("\u{4}id=1\u{9}fn=Ki=tch\u{4}ID=2\u{2}rs".utf8)
    var service: DNSServiceRef?
    DNSServiceRegister(
      &service, 0, onlyHere, "One · two", kind, nil, "everyfin-test.local.", UInt16(8009).bigEndian,
      UInt16(texts.count), texts, nil, nil)
    let offer = Offer(addresses: ["192.0.2.7"], port: 8009, texts: ["id": "1", "fn": "Ki=tch", "rs": ""])
    listen(for: .there([offer])) { reports }
    expect("it finds who is there, and says where and what it is", reports.last, .there([offer]))

    DNSServiceRefDeallocate(service)
    listen(for: .there([])) { reports }
    expect("whoever leaves is gone", reports.last, .there([]))

    let count = reports.count
    sut = nil
    DNSServiceRegister(
      &service, 0, onlyHere, "Three", kind, nil, "everyfin-test.local.", UInt16(8009).bigEndian, 0, nil, nil, nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
    expect("nothing is heard once nobody keeps it", reports.count, count)
    expect("and the search is gone", sut == nil, true)
    DNSServiceRefDeallocate(service)
    DNSServiceRefDeallocate(line)
  }
#endif

private func testLight() {
  var sut = Light()
  expect("a film gets the light that somebody wants", sut.want(0.8, now: 0.3), 0.8)
  expect("and another one while it plays", sut.want(0.9, now: 0.8), 0.9)
  expect("other apps have the light from before", sut.leave(), 0.3)
  expect("a wish from out of sight waits", sut.want(0.7, now: 0.3), nil)
  expect("the film has its own again", sut.comeBack(now: 0.3004), 0.7)
  expect("after the film it is as before", sut.want(nil, now: 0.7), 0.3)
  expect("then nothing is changed any more", [sut.leave(), sut.comeBack(now: 0.5), sut.want(nil, now: 0.5)], [nil, nil, nil])

  _ = sut.want(0.8, now: 0.3)
  _ = sut.leave()
  expect("what somebody has set elsewhere stays", sut.comeBack(now: 0.5), nil)
  expect("also after the film", sut.want(nil, now: 0.5), nil)

  _ = sut.want(0.8, now: 0.3)
  _ = sut.leave()
  expect("a film that ends out of sight changes nothing there", sut.want(nil, now: 0.3), nil)
  expect("nor later", sut.comeBack(now: 0.3), nil)
}

private func testPortion() {
  let range = "bytes=100-199"
  expect("a portion is all that was asked for", isPortion(range, status: 206, span: "bytes 100-199/1000"), true)
  expect("also of a file whose length nobody says", isPortion(range, status: 206, span: "bytes 100-199/*"), true)
  expect("another portion is not", isPortion(range, status: 206, span: "bytes 100-1999/10000"), false)
  expect("nor is one that nobody describes", isPortion(range, status: 206, span: nil), false)
  expect("nor is the whole file", isPortion(range, status: 200, span: nil), false)
  expect("a whole file is, where nobody asked for less", isPortion(nil, status: 200, span: nil), true)
  for status in [401, 404, 416, 503] {
    expect("\(status) brings no portion", isPortion(range, status: status, span: "bytes 100-199/1000"), false)
    expect("\(status) brings no file", isPortion(nil, status: status, span: nil), false)
  }
}

private let cases = try JSONDecoder().decode(
  [PictureCase].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
testPictureArea(cases)
testWatch()
testLight()
testPortion()
#if canImport(dnssd)
  testServiceSearch()
#endif
print(failures == 0 ? "All tests passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
