import ActivityKit
import Foundation

/// An order's live card on the Lock Screen and in the Dynamic Island. In both
/// targets: Runner starts and moves the card, DropLive draws it.
///
/// The names are the server's too (vesopa_server/src/drop_push.js sends the
/// content state through Apple), so do not rename any of them.
@available(iOS 16.1, *)
struct DropOrderAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// "Being prepared".
    var headline: String
    /// "Scrum V Café & Bistro is making your order."
    var detail: String
    /// How many of `stages` the order has reached.
    var stage: Int
    /// 4 for a collection, 5 for a delivery.
    var stages: Int
    /// "active", "problem", "done" or "stopped".
    var state: String
  }

  /// The order's public id.
  var order: String
  /// The number the restaurant calls out.
  var number: Int
  var restaurant: String
  var delivery: Bool
}

@available(iOS 16.1, *)
extension DropOrderAttributes.ContentState {
  /// Read leniently. ActivityKit drops a message it cannot read without a word,
  /// and the card would then stand still: a value that is missing, or 2.0 where
  /// 2 was meant, must not cost the person the whole update.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    headline = try c.decode(String.self, forKey: .headline)
    detail = (try? c.decode(String.self, forKey: .detail)) ?? ""
    stage = c.whole(.stage) ?? 0
    stages = c.whole(.stages) ?? 4
    state = (try? c.decode(String.self, forKey: .state)) ?? "active"
  }

  /// Nothing more will happen to the order.
  var finished: Bool { state == "done" || state == "stopped" }
}

extension KeyedDecodingContainer {
  fileprivate func whole(_ key: Key) -> Int? {
    if let n = try? decode(Int.self, forKey: key) { return n }
    if let d = try? decode(Double.self, forKey: key), d.isFinite, abs(d) < 1000 { return Int(d) }
    return nil
  }
}
