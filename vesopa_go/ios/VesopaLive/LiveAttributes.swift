import ActivityKit
import Foundation

/// What the server sends for the two live boxes, exactly as agreed (go_live.js
/// is the other side). In both targets: Runner follows the boxes, VesopaLive
/// draws them. The server names these types ("attributes-type"), so do not
/// rename them.
///
/// Read leniently: a value that is missing, or 14.0 where 14 was meant, must
/// never cost the venue its whole box, which is what ActivityKit does with a
/// message it cannot read.

/// The orders box: the order that changed last, and how many are live.
@available(iOS 16.1, *)
struct OrdersAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// 0 Taken, 1 Being made, 2 Ready, 3 Paid.
    var stage: Int
    /// The order's number. May be empty: then the place leads.
    var number: String
    /// "Table 7", "Takeaway · Rhys".
    var place: String
    var items: Int
    /// Unix seconds the order was taken. The box counts from it by itself.
    var since: Int
    /// Orders not finished.
    var live: Int
    /// "£24.60", only when it is paid.
    var amount: String
    /// The signed action of the button. Empty: no button.
    var act: String
  }

  var venue: String
}

/// The TV box: what is on which TV.
@available(iOS 16.1, *)
struct CastAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// The signed actions of the buttons. Empty: no button.
    struct Acts: Codable, Hashable {
      var kitchen: String
      var customer: String
      var nowplaying: String
      var stop: String
    }

    /// "kitchen", "customer" or "nowplaying".
    var role: String
    var tv: String
    var since: Int
    var ready: Int
    var making: Int
    var act: Acts
  }
}

@available(iOS 16.1, *)
extension OrdersAttributes {
  init(from decoder: Decoder) throws {
    venue = try decoder.container(keyedBy: CodingKeys.self).words(.venue)
  }
}

@available(iOS 16.1, *)
extension OrdersAttributes.ContentState {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    stage = min(max(c.whole(.stage), 0), 3)
    number = c.words(.number)
    place = c.words(.place)
    items = c.whole(.items)
    since = c.whole(.since)
    live = c.whole(.live)
    amount = c.words(.amount)
    act = c.words(.act)
  }

  var taken: Date { Date(timeIntervalSince1970: TimeInterval(since)) }
}

@available(iOS 16.1, *)
extension CastAttributes.ContentState {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    role = c.words(.role)
    tv = c.words(.tv)
    since = c.whole(.since)
    ready = c.whole(.ready)
    making = c.whole(.making)
    act = (try? c.decode(Acts.self, forKey: .act)) ?? Acts(kitchen: "", customer: "", nowplaying: "", stop: "")
  }

  var started: Date { Date(timeIntervalSince1970: TimeInterval(since)) }
}

@available(iOS 16.1, *)
extension CastAttributes.ContentState.Acts {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    kitchen = c.words(.kitchen)
    customer = c.words(.customer)
    nowplaying = c.words(.nowplaying)
    stop = c.words(.stop)
  }
}

extension KeyedDecodingContainer {
  fileprivate func words(_ key: Key) -> String {
    if let s = try? decode(String.self, forKey: key) { return s }
    if let n = try? decode(Int.self, forKey: key) { return String(n) }
    return ""
  }

  fileprivate func whole(_ key: Key) -> Int {
    if let n = try? decode(Int.self, forKey: key) { return n }
    if let d = try? decode(Double.self, forKey: key), d.isFinite, abs(d) < 1e15 { return Int(d) }
    if let s = try? decode(String.self, forKey: key) { return Int(s) ?? 0 }
    return 0
  }
}
