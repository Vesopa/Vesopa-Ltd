import ActivityKit
import Foundation

/// The live card of each order: started and moved here while the app is open,
/// and by the server through Apple when it is not. DropLive draws it.
///
/// iOS keeps a card when the app is closed, so the cards that are running are
/// found again at every start. One card for an order, never two.
@available(iOS 16.2, *)
@MainActor
final class LiveActivities {
  typealias Card = Activity<DropOrderAttributes>
  typealias Look = DropOrderAttributes.ContentState

  static let shared = LiveActivities()

  /// With no news for this long the card says it may be out of date.
  private static let staleAfter: TimeInterval = 2 * 3600
  /// How long a finished order stays on the Lock Screen.
  private static let staysFor: TimeInterval = 15 * 60
  /// iOS ends every card after eight hours.
  private static let longest: TimeInterval = 8 * 3600

  private var cards: [String: Card] = [:]
  private var followed = Set<String>()
  /// Cards that have come to their end. When iOS then takes one off the screen
  /// it is not the person closing it.
  private var ended = Set<String>()

  /// The cards' own tokens, and orders whose card has gone, by order: kept
  /// until Dart is there to be told.
  private var tokens: [String: String] = [:]
  private var lost = Set<String>()
  private var tell: (@MainActor (String, String?) -> Void)?

  /// Whether the person lets this app show live cards on this device.
  var allowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

  /// Dart is there: what it has missed, then everything as it happens.
  func listen(_ tell: @escaping @MainActor (String, String?) -> Void) {
    findCards()
    self.tell = tell
    for (order, token) in tokens { tell(order, token) }
    for order in lost { tell(order, nil) }
    lost = []
  }

  func findCards() {
    for card in Card.activities { follow(card) }
  }

  /// Whether this order has a card here that can be tapped, one that is over and
  /// not yet taken off the screen too. What was kept answers as well: the app may
  /// have been started by the tap, before iOS has told it of its cards.
  func has(_ order: String) -> Bool {
    cards[order] != nil || Card.activities.contains { $0.attributes.order == order }
      || Kept.began(order, within: Self.longest)
  }

  /// `live`: shows this order's card as it is now. True when there is a card,
  /// false when there is none: not allowed, closed by the person, or finished
  /// before there was one.
  func show(_ args: [String: Any]) async -> Bool {
    guard let order = args["order"] as? String, OrderLink.valid(order),
      let headline = args["headline"] as? String,
      let stage = args["stage"] as? Int, let stages = args["stages"] as? Int,
      let state = args["state"] as? String
    else { return false }
    // Apple takes 4 KB for the whole card, and a restaurant writes its own note
    // when it refuses an order.
    let look = Look(
      headline: String(headline.prefix(120)), detail: String((args["detail"] as? String ?? "").prefix(300)),
      stage: stage, stages: stages, state: state)

    guard allowed else {
      // Turned off in Settings, which is not closing this order's card.
      Kept.forget(order)
      return false
    }
    findCards()
    if let card = cards[order] {
      if card.activityState != .ended {
        if look.finished { await end(card, look) } else { await move(card, look) }
        return true
      }
      if look.finished || card.content.state.finished { return true }
      if Kept.closed(order) { return false }
      // iOS ended it for its age: a new one takes its place.
      cards[order] = nil
      Kept.forget(order)
      await card.end(nil, dismissalPolicy: .immediate)
    }
    if look.finished {
      Kept.forget(order)
      return false
    }
    if Kept.closed(order) { return false }
    if Kept.began(order, within: Self.longest) {
      // It had a card, which went while the app was closed: the person's doing.
      Kept.close(order)
      gone(order)
      return false
    }
    return start(args, order, look)
  }

  private func start(_ args: [String: Any], _ order: String, _ look: Look) -> Bool {
    // Another look at the order may have started it while this one waited.
    if cards[order] != nil { return true }
    let attributes = DropOrderAttributes(
      order: order, number: args["number"] as? Int ?? 0,
      restaurant: String((args["restaurant"] as? String ?? "").prefix(80)),
      delivery: args["delivery"] as? Bool ?? false)
    do {
      let card = try Card.request(attributes: attributes, content: Self.content(look), pushType: .token)
      Kept.begin(order)
      follow(card)
      return true
    } catch {
      NSLog("[vesopa] no live card: \(error.localizedDescription)")
      return false
    }
  }

  private func move(_ card: Card, _ look: Look) async {
    // Dart looks at an open order every few seconds: only what changed, or
    // when the card would soon call itself out of date.
    let left = card.content.staleDate?.timeIntervalSinceNow ?? 0
    if card.content.state == look, left > Self.staleAfter / 2 { return }
    await card.update(Self.content(look))
  }

  private func end(_ card: Card, _ look: Look) async {
    let order = card.attributes.order
    ended.insert(card.id)
    tokens[order] = nil
    Kept.forget(order)
    await card.end(
      ActivityContent(state: look, staleDate: nil),
      dismissalPolicy: .after(Date().addingTimeInterval(Self.staysFor)))
  }

  private static func content(_ look: Look) -> ActivityContent<Look> {
    ActivityContent(state: look, staleDate: Date().addingTimeInterval(staleAfter))
  }

  /// `live.stop`: the person turned order notifications off.
  func stop() async {
    let all = Card.activities
    for card in all { ended.insert(card.id) }
    cards = [:]
    tokens = [:]
    lost = []
    Kept.forgetAll()
    for card in all { await card.end(nil, dismissalPolicy: .immediate) }
  }

  /// The person asks for live updates again: a closed card may come back.
  func wantedAgain() { Kept.reopenAll() }

  // MARK: Following a card

  private func follow(_ card: Card) {
    guard card.activityState != .dismissed, followed.insert(card.id).inserted else { return }
    let order = card.attributes.order
    if let other = cards[order], other.id != card.id, other.activityState != .ended {
      // Never two for one order.
      ended.insert(card.id)
      Task { await card.end(nil, dismissalPolicy: .immediate) }
      return
    }
    cards[order] = card
    if card.activityState == .ended {
      ended.insert(card.id)
    } else if let token = card.pushToken {
      has(card, token)
    }
    Task { [weak self] in
      for await token in card.pushTokenUpdates { self?.has(card, token) }
    }
    Task { [weak self] in
      for await state in card.activityStateUpdates {
        self?.changed(card, state)
        if state == .dismissed { return }
      }
    }
  }

  /// A new token takes the place of the one before it.
  private func has(_ card: Card, _ token: Data) {
    let order = card.attributes.order
    guard cards[order]?.id == card.id, !ended.contains(card.id), tokens[order] != token.hex else { return }
    tokens[order] = token.hex
    lost.remove(order)
    tell?(order, token.hex)
  }

  private func changed(_ card: Card, _ state: ActivityState) {
    guard state == .ended || state == .dismissed else { return }
    let order = card.attributes.order
    let expected = !ended.insert(card.id).inserted
    guard cards[order]?.id == card.id else { return }
    tokens[order] = nil
    if state == .dismissed { cards[order] = nil }
    guard !expected, !card.content.state.finished else { return }
    // Closed by the person, or ended by iOS for its age. Nothing can move it any
    // more, so the server has to know: plain notifications take over.
    if allowed, Kept.began(order, within: Self.longest) { Kept.close(order) } else { Kept.forget(order) }
    gone(order)
  }

  private func gone(_ order: String) {
    tokens[order] = nil
    if let tell { tell(order, nil) } else { lost.insert(order) }
  }
}

/// What must outlast the app being closed: which orders have had a card, and
/// which cards the person closed, so that the next look at the order does not
/// put one back. Ids and times only, on this device, for three days.
private enum Kept {
  private static let beganKey = "live_card_began"
  private static let closedKey = "live_card_closed"

  static func begin(_ order: String) { edit(beganKey) { $0[order] = Date().timeIntervalSince1970 } }

  static func close(_ order: String) {
    edit(beganKey) { $0[order] = nil }
    edit(closedKey) { $0[order] = Date().timeIntervalSince1970 }
  }

  static func forget(_ order: String) {
    edit(beganKey) { $0[order] = nil }
    edit(closedKey) { $0[order] = nil }
  }

  static func reopenAll() { UserDefaults.standard.removeObject(forKey: closedKey) }

  static func forgetAll() {
    UserDefaults.standard.removeObject(forKey: beganKey)
    UserDefaults.standard.removeObject(forKey: closedKey)
  }

  static func closed(_ order: String) -> Bool { read(closedKey)[order] != nil }

  static func began(_ order: String, within: TimeInterval) -> Bool {
    guard let at = read(beganKey)[order] else { return false }
    return Date().timeIntervalSince1970 - at < within
  }

  private static func read(_ key: String) -> [String: Double] {
    let old = Date().timeIntervalSince1970 - 3 * 24 * 3600
    return (UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]).filter { $0.value > old }
  }

  private static func edit(_ key: String, _ change: (inout [String: Double]) -> Void) {
    let before = read(key)
    var after = before
    change(&after)
    if after != before { UserDefaults.standard.set(after, forKey: key) }
  }
}
