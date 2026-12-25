import Foundation

/// `vesopadrop://order/<public id>`: what a tap on the live card opens. DropLive
/// writes it and Runner reads it, so both come from here.
enum OrderLink {
  static let scheme = "vesopadrop"

  /// Any app can open this link and anything can arrive in a notification, so
  /// only what looks like an order's public id goes any further.
  static func valid(_ id: String) -> Bool {
    (16...64).contains(id.utf8.count)
      && id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
  }

  static func url(for order: String) -> URL? {
    valid(order) ? URL(string: "\(scheme)://order/\(order)") : nil
  }

  /// The order's public id, or nil when the link is not one of ours.
  static func order(in url: URL) -> String? {
    guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "order" else { return nil }
    let id = String(url.path.dropFirst())
    return valid(id) ? id : nil
  }
}
