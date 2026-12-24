import Foundation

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

private let cases = try JSONDecoder().decode(
  [PictureCase].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
testPictureArea(cases)
testWatch()
print(failures == 0 ? "All tests passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
