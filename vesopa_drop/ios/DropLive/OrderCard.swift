import ActivityKit
import SwiftUI
import WidgetKit

/// The app's colours (lib/app/theme.dart). The card is always the app's own
/// black, on a light phone too: iOS colours a card and what is in it at
/// different moments, and one that followed the phone can come out white on
/// white.
enum Look {
  static let ink = Color(hex: 0x0B0B0A)
  static let white = Color(hex: 0xF5F5F2)
  static let soft = Color(hex: 0xC9C9C2)
  static let lime = Color(hex: 0xA5C715)
  static let amber = Color(hex: 0xF2B84B)
  static let grey = Color(hex: 0xA3A39C)
  /// A step still to come.
  static let empty = Color(hex: 0x3A3A36)
}

extension Color {
  fileprivate init(hex: UInt32) {
    self.init(
      red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
  }
}

/// One order as every size of the card shows it: the words, how far along it
/// is, and the calm colour of how it is going.
struct OrderCard {
  enum Mood { case going, problem, stopped, done }

  let restaurant: String
  let number: Int
  let headline: String
  let detail: String
  let stage: Int
  let stages: Int
  let mood: Mood
  /// No news for two hours, on an order that is not finished.
  let stale: Bool
  let url: URL?

  private let delivery: Bool

  init(_ context: ActivityViewContext<DropOrderAttributes>) {
    let order = context.attributes
    let state = context.state
    restaurant = order.restaurant
    number = order.number
    delivery = order.delivery
    url = OrderLink.url(for: order.order)
    headline = state.headline
    // As the server says, but never a bar nobody could read.
    stages = min(max(state.stages, 1), 8)
    stage = min(max(state.stage, 0), stages)
    switch state.state {
    case "problem": mood = .problem
    case "stopped": mood = .stopped
    case "done": mood = .done
    default: mood = .going
    }
    stale = context.isStale && !state.finished
    detail = stale ? "This may be out of date. Tap to check." : state.detail
  }

  var tint: Color {
    switch mood {
    case .going, .done: return Look.lime
    case .problem: return Look.amber
    case .stopped: return Look.grey
    }
  }

  /// A scooter for a delivery, a bag for a collection.
  var service: String {
    guard delivery else { return "bag.fill" }
    if #available(iOS 18.0, *) { return "moped.fill" }
    return "scooter"
  }

  /// How it ended, or that something is wrong. Nil while it is going well.
  var mark: String? {
    switch mood {
    case .going: return nil
    case .problem: return "exclamationmark"
    case .stopped: return "xmark"
    case .done: return "checkmark"
    }
  }

  /// The number the restaurant calls out.
  var called: String { number > 0 ? "Order \(number)" : "" }

  // MARK: For VoiceOver

  private var step: String { mood == .going || mood == .problem ? "Step \(stage) of \(stages)." : "" }

  var spokenOrder: String { [restaurant, called].filter { !$0.isEmpty }.joined(separator: ", ") }

  var spokenState: String {
    let how = [headline, detail].filter { !$0.isEmpty }
      .map { ".!?".contains($0.last ?? " ") ? $0 : "\($0)." }
    return (how + [step]).filter { !$0.isEmpty }.joined(separator: " ")
  }

  var spoken: String { "\(spokenOrder). \(spokenState)" }
}

/// The small lime square that stands for the app's logo: a bag or a scooter,
/// then how the order ended.
struct OrderTile: View {
  let card: OrderCard
  let size: CGFloat

  var body: some View {
    Image(systemName: card.mark ?? card.service)
      .font(.system(size: size * 0.46, weight: .bold))
      .foregroundStyle(Look.ink)
      .frame(width: size, height: size)
      .background(card.tint, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
  }
}

/// One piece for each step, filled as far as the order has got.
struct StageBar: View {
  let card: OrderCard
  var height: CGFloat = 6
  var gap: CGFloat = 4

  var body: some View {
    HStack(spacing: gap) {
      ForEach(0..<card.stages, id: \.self) { step in
        Capsule()
          .fill(step < card.stage ? card.tint.opacity(card.stale ? 0.5 : 1) : Look.empty)
          .frame(height: height)
      }
    }
  }
}

/// The same as a ring, where there is only room for a dot.
struct StageRing: View {
  let card: OrderCard

  var body: some View {
    ZStack {
      Circle().stroke(Look.empty, lineWidth: 2.5)
      Circle()
        .trim(from: 0, to: CGFloat(card.stage) / CGFloat(card.stages))
        .stroke(card.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        .rotationEffect(.degrees(-90))
      Image(systemName: card.mark ?? card.service)
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(card.tint)
    }
    .padding(1.5)
    .frame(width: 23, height: 23)
  }
}
