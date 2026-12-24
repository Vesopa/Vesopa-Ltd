import XCTest

@testable import Runner

/// The live boxes read exactly what the server sends (vesopa_server/src/go_live.js):
/// a message ActivityKit cannot read is a box that never comes.
final class LiveAttributesTests: XCTestCase {
  private func read<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
  }

  func testAnOrderBeingMade() throws {
    guard #available(iOS 16.1, *) else { return }
    let a = try read(OrdersAttributes.self, #"{"venue":"The Vesopa Kitchen"}"#)
    XCTAssertEqual(a.venue, "The Vesopa Kitchen")
    let s = try read(
      OrdersAttributes.ContentState.self,
      #"{"stage":1,"number":"14","place":"Table 7","items":4,"since":1766600520,"live":5,"amount":"","act":"abc.def"}"#)
    XCTAssertEqual(
      s, .init(stage: 1, number: "14", place: "Table 7", items: 4, since: 1_766_600_520, live: 5, amount: "", act: "abc.def"))
    XCTAssertEqual(s.taken.timeIntervalSince1970, 1_766_600_520)
  }

  func testAPaidOrder() throws {
    guard #available(iOS 16.1, *) else { return }
    let s = try read(
      OrdersAttributes.ContentState.self,
      #"{"stage":3,"number":"","place":"Takeaway · Rhys","items":1,"since":1766600520,"live":0,"amount":"£24.60","act":""}"#)
    XCTAssertEqual(s.stage, 3)
    XCTAssertEqual(s.amount, "£24.60")
    XCTAssertEqual(s.number, "")
  }

  func testATVThatIsOn() throws {
    guard #available(iOS 16.1, *) else { return }
    _ = try read(CastAttributes.self, "{}")
    let s = try read(
      CastAttributes.ContentState.self,
      #"{"role":"kitchen","tv":"Counter TV","since":1766599320,"ready":2,"making":3,"act":{"kitchen":"a","customer":"b","nowplaying":"c","stop":"d"}}"#)
    XCTAssertEqual(
      s,
      .init(
        role: "kitchen", tv: "Counter TV", since: 1_766_599_320, ready: 2, making: 3,
        act: .init(kitchen: "a", customer: "b", nowplaying: "c", stop: "d")))
  }

  /// A small slip on the server must not cost the venue its box.
  func testReadsAroundASlip() throws {
    guard #available(iOS 16.1, *) else { return }
    let s = try read(
      OrdersAttributes.ContentState.self,
      #"{"stage":7,"number":14,"place":null,"items":"4","since":1766600520.418,"extra":true}"#)
    XCTAssertEqual(
      s, .init(stage: 3, number: "14", place: "", items: 4, since: 1_766_600_520, live: 0, amount: "", act: ""))
    let c = try read(CastAttributes.ContentState.self, #"{"role":"customer","tv":"Bar","act":null}"#)
    XCTAssertEqual(c.act.stop, "")
  }

  /// ActivityKit keeps a box as JSON too, so what is written is read again.
  func testWritesWhatItReads() throws {
    guard #available(iOS 16.1, *) else { return }
    let s = OrdersAttributes.ContentState(
      stage: 2, number: "14", place: "Table 7", items: 4, since: 1_766_600_520, live: 5, amount: "", act: "x")
    let back = try JSONDecoder().decode(OrdersAttributes.ContentState.self, from: JSONEncoder().encode(s))
    XCTAssertEqual(back, s)
  }
}
