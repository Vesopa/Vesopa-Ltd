import ActivityKit
import SwiftUI
import WidgetKit

/// The orders box: one box for the whole venue, showing the order that changed
/// last (its number big, where it goes, how long it has waited, its four
/// steps and the button for the next one) and how many are live.
struct OrdersLive: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: OrdersAttributes.self) { context in
      ByFamily {
        OrdersBox(state: context.state, stale: context.isStale)
      } small: {
        OrdersSmall(state: context.state, stale: context.isStale)
      }
    } dynamicIsland: { context in
      let s = context.state
      return DynamicIsland {
        // iOS keeps the middle of the first row for the camera, so what the
        // order is stands beside it and the order itself right under it.
        DynamicIslandExpandedRegion(.leading) {
          Text(s.title)
            .live(13, .semibold, most: 1.2)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.leading, 6)
        }
        DynamicIslandExpandedRegion(.trailing) {
          if s.live > 0 {
            Text("orders.live \(s.live)")
              .live(13, most: 1.2)
              .foregroundStyle(LiveLook.muted)
              .lineLimit(1)
              .minimumScaleFactor(0.7)
              .padding(.trailing, 6)
          }
        }
        DynamicIslandExpandedRegion(.bottom) {
          OrdersIsland(state: s, stale: context.isStale)
        }
      } compactLeading: {
        GoMark(size: 24)
      } compactTrailing: {
        OrdersCompact(state: s)
      } minimal: {
        OrdersMinimal(state: s)
      }
      .keylineTint(LiveLook.lime)
    }
    .smallBoxToo()
  }
}

extension OrdersAttributes.ContentState {
  /// The box's first words.
  var title: LocalizedStringKey {
    switch stage {
    case 0: return "title.0"
    case 1: return "title.1"
    case 2: return "title.2"
    default: return "title.3"
    }
  }

  /// The button's word: the next step.
  var press: LocalizedStringKey {
    switch stage {
    case 0: return "press.0"
    case 1: return "press.1"
    default: return "press.2"
    }
  }

  /// For VoiceOver: what the button does, and to which order.
  var pressAloud: LocalizedStringKey {
    let which = number.isEmpty ? place : number
    switch stage {
    case 0: return "voice.press.0 \(which)"
    case 1: return "voice.press.1 \(which)"
    default: return "voice.press.2 \(which)"
    }
  }

  /// "4 items, now" as it comes in, "4 items, waiting 6 minutes" after that,
  /// and once paid "4 items, taken at 18:35". So too when the box is [stale]: the
  /// order may be long gone, and is not said to be waiting. With [brief] only how
  /// long, which is what a cook looks for.
  func waiting(brief: Bool = false, stale: Bool = false) -> Text {
    if since <= 0 { return items > 0 ? Text("items \(items)") : Text(title) }
    let how: Text
    if stage >= 3 || stale {
      how = Text("taken.at \(Text(taken, style: .time))")
    } else if stage == 0, let said = ago(taken) {
      how = said
    } else {
      how = Text("waiting \(counting(from: taken))")
    }
    return items > 0 && !brief ? Text("\(Text("items \(items)")), \(how)") : how
  }

  /// "Order 14 · Table 7", or whichever of the two there is.
  var named: Text {
    if number.isEmpty { return Text(verbatim: place) }
    return place.isEmpty ? Text("order \(number)") : Text("\(Text("order \(number)")) · \(place)")
  }
}

/// The box on the Lock Screen of an iPhone and an iPad, and in StandBy.
struct OrdersBox: View {
  var state: OrdersAttributes.ContentState
  var stale = false

  var body: some View {
    LiveBox(height: 160) {
      // The first that fits: everything, then without the steps' words, then
      // without the first line too.
      ViewThatFits(in: .vertical) {
        rows(head: true, words: true)
        rows(head: true, words: false)
        rows(head: false, words: false)
      }
    }
  }

  private func rows(head: Bool, words: Bool) -> some View {
    VStack(spacing: 0) {
      if head {
        OrdersHead(state: state, stale: stale)
        Spacer(minLength: 6)
      }
      OrdersRow(state: state, stale: stale)
      Spacer(minLength: 6)
      Steps(stage: state.stage, words: words)
    }
  }
}

private struct OrdersHead: View {
  var state: OrdersAttributes.ContentState
  var stale: Bool

  var body: some View {
    HStack(spacing: 8) {
      GoTile(size: 22)
      Text(state.title).live(13, .semibold, most: 1.4)
      Spacer(minLength: 8)
      Group {
        if stale {
          // Half an hour with no word from the server: say so, rather than
          // show an old number as if it were true now.
          Text("stale")
        } else if state.live > 0 {
          Text("orders.live \(state.live)")
        }
      }
      .live(13, most: 1.4)
      .foregroundStyle(LiveLook.muted)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    .accessibilityElement(children: .combine)
  }
}

private struct OrdersRow: View {
  var state: OrdersAttributes.ContentState
  var stale: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var letters

  /// Smaller for a long number, so where it goes can still be read.
  private var big: CGFloat { state.number.count < 4 ? 44 : state.number.count == 4 ? 34 : 28 }

  var body: some View {
    HStack(spacing: 14) {
      HStack(spacing: 14) {
        if !state.number.isEmpty {
          Text(verbatim: state.number)
            .live(big, .bold, most: 1.15)
            .tracking(-1)
            .foregroundStyle(LiveLook.lime)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .rolls(reduced)
            .fixedSize(horizontal: state.number.count < 5, vertical: false)
            .accessibilityLabel(Text("order \(state.number)"))
        }
        VStack(alignment: .leading, spacing: 1) {
          if !state.place.isEmpty {
            Text(verbatim: state.place)
              .live(state.number.isEmpty ? 22 : 18, .semibold, most: 1.35)
              .lineLimit(1)
              .minimumScaleFactor(0.65)
          }
          state.waiting(brief: letters >= .xxxLarge, stale: stale)
            .shortensTime(state.stage < 3 && !stale)
            .live(14, most: 1.35)
            .foregroundStyle(LiveLook.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .rolls(reduced)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .accessibilityElement(children: .combine)
      if state.stage >= 3 {
        if !state.amount.isEmpty {
          Text(verbatim: state.amount)
            .live(22, .bold, most: 1.3)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .layoutPriority(1)
        }
      } else if stale {
        OpenGo().layoutPriority(1)
      } else {
        OrderButton(state: state)
      }
    }
    .frame(minHeight: 44)
  }
}

private struct OrderButton: View {
  var state: OrdersAttributes.ContentState

  var body: some View {
    ActButton(act: state.act, fill: LiveLook.lime) {
      Text(state.press)
        .live(15, .semibold, most: 1.25)
        .foregroundStyle(LiveLook.onLime)
        .padding(.horizontal, 18)
    }
    .accessibilityLabel(Text(state.pressAloud))
    .layoutPriority(1)
  }
}

/// The Dynamic Island held open, under the camera.
struct OrdersIsland: View {
  var state: OrdersAttributes.ContentState
  var stale = false
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 12) {
        GoTile(size: 40)
        VStack(alignment: .leading, spacing: 1) {
          state.named
            .live(18, .semibold, most: 1.15)
            .foregroundStyle(.white)
          state.waiting(stale: stale)
            .shortensTime(state.stage < 3 && !stale)
            .live(14, most: 1.15)
            .foregroundStyle(LiveLook.muted)
            .rolls(reduced)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        if state.stage >= 3 {
          if !state.amount.isEmpty {
            Text(verbatim: state.amount).live(20, .bold, most: 1.15).foregroundStyle(.white).lineLimit(1)
          }
        } else if stale {
          OpenGo()
        } else {
          OrderButton(state: state)
        }
      }
      Steps(stage: state.stage)
    }
    // Its own height, or iOS squeezes the letters rather than the gaps.
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 6)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
  }
}

/// Beside the camera while somebody works: "14 · 6 min", or what was paid.
struct OrdersCompact: View {
  var state: OrdersAttributes.ContentState

  var body: some View {
    words
      .font(.system(size: 14, weight: .semibold))
      .shortensTime()
      .foregroundStyle(LiveLook.lime)
      .lineLimit(1)
      .minimumScaleFactor(0.85)
      .multilineTextAlignment(.trailing)
      .frame(maxWidth: 70, alignment: .trailing)
      .accessibilityLabel(Text("\(state.named), \(Text(state.title)), \(state.waiting())"))
  }

  private var words: Text {
    if state.stage >= 3 { return Text(state.amount.isEmpty ? state.number : state.amount) }
    if state.since <= 0 { return Text(verbatim: state.number) }
    let time = counting(from: state.taken, small: true)
    return state.number.isEmpty ? time : Text("\(state.number) · \(time)")
  }
}

/// The smallest: beside another app's box. The order's number says most.
struct OrdersMinimal: View {
  var state: OrdersAttributes.ContentState

  var body: some View {
    if state.number.isEmpty || state.number.count > 4 {
      GoMark(size: 22)
        .accessibilityHidden(false)
        .accessibilityLabel(Text("\(state.named), \(Text(state.title))"))
    } else {
      Text(verbatim: state.number)
        .font(.system(size: 15, weight: .bold))
        .foregroundStyle(LiveLook.lime)
        .minimumScaleFactor(0.5)
        .lineLimit(1)
        .accessibilityLabel(Text("\(state.named), \(Text(state.title))"))
    }
  }
}

/// An Apple Watch's or a car's box: the number, where, and how far.
struct OrdersSmall: View {
  var state: OrdersAttributes.ContentState
  var stale = false

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 8) {
        if !state.number.isEmpty {
          Text(verbatim: state.number)
            .font(.system(size: 28, weight: .bold))
            .foregroundStyle(LiveLook.lime)
        }
        VStack(alignment: .leading, spacing: 0) {
          if !state.place.isEmpty {
            Text(verbatim: state.place).font(.system(size: 15, weight: .semibold))
          }
          Text(stale ? "stale" : state.title).font(.system(size: 13)).foregroundStyle(LiveLook.muted)
        }
        Spacer(minLength: 0)
      }
      Steps(stage: state.stage, words: false)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .foregroundStyle(.white)
    .padding(10)
    .activityBackgroundTint(LiveLook.box)
  }
}
