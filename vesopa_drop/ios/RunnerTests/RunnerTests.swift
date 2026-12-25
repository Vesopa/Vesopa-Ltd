import Foundation
import Testing

@testable import Runner

struct OrderLinkTests {
  private let id = "0123456789abcdef0123456789ABCDEF"

  @Test func readsWhatTheLiveCardWrites() throws {
    let url = try #require(OrderLink.url(for: id))
    #expect(url.absoluteString == "vesopadrop://order/\(id)")
    #expect(OrderLink.order(in: url) == id)
  }

  @Test(arguments: [
    "", "short", "0123456789abcde", String(repeating: "a", count: 65), "0123456789abcdef\n", "0123456789abcde/",
    "../../../../../../etc", "0123456789abcd%20", "０１２３４５６７８９０１２３４５６",
  ])
  func refusesAnythingElseAsAnId(_ id: String) {
    #expect(!OrderLink.valid(id))
    #expect(OrderLink.url(for: id) == nil)
  }

  @Test(arguments: [
    "https://order/0123456789abcdef", "vesopadrop://pay/0123456789abcdef", "vesopadrop://order/",
    "vesopadrop://order/0123456789abcdef/x", "vesopadrop:0123456789abcdef",
  ])
  func ignoresOtherLinks(_ link: String) throws {
    #expect(OrderLink.order(in: try #require(URL(string: link))) == nil)
  }
}

/// The content state as the server sends it (vesopa_server/src/drop_push.js).
struct LiveCardStateTests {
  @available(iOS 16.1, *)
  private func read(_ json: String) throws -> DropOrderAttributes.ContentState {
    try JSONDecoder().decode(DropOrderAttributes.ContentState.self, from: Data(json.utf8))
  }

  @available(iOS 16.1, *)
  @Test func readsTheServersMessage() throws {
    let state = try read(
      #"{"headline":"Being prepared","detail":"Nearly there.","stage":2,"stages":5,"state":"active"}"#)
    #expect(state.headline == "Being prepared" && state.detail == "Nearly there.")
    #expect(state.stage == 2 && state.stages == 5 && !state.finished)
  }

  @available(iOS 16.1, *)
  @Test func aMissingOrOddValueDoesNotLoseTheUpdate() throws {
    let state = try read(#"{"headline":"Delivered. Enjoy!","stage":5.0,"state":"done","later":true}"#)
    #expect(state.detail == "" && state.stage == 5 && state.stages == 4 && state.finished)
  }

  @available(iOS 16.1, *)
  @Test func writesWhatItReads() throws {
    let state = try read(#"{"headline":"Order cancelled","detail":"","stage":1,"stages":4,"state":"stopped"}"#)
    #expect(try JSONDecoder().decode(DropOrderAttributes.ContentState.self, from: JSONEncoder().encode(state)) == state)
    #expect(state.finished)
  }
}
