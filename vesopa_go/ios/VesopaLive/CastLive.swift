import ActivityKit
import SwiftUI
import WidgetKit

/// The TV box: what Vesopa Play shows on which TV since when, the two other
/// screens it can change to, and Stop.
struct CastLive: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: CastAttributes.self) { context in
      ByFamily {
        CastBox(state: context.state, stale: context.isStale)
      } small: {
        CastSmall(state: context.state)
      }
    } dynamicIsland: { context in
      let s = context.state
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          GoTile(size: 34).padding(.leading, 6)
        }
        DynamicIslandExpandedRegion(.trailing) {
          if s.role == "kitchen", s.ready > 0 {
            Text("ready \(s.ready)")
              .live(13, .semibold, most: 1.2)
              .foregroundStyle(LiveLook.lime)
              .lineLimit(1)
              .minimumScaleFactor(0.7)
              .frame(height: 34)
              .padding(.trailing, 6)
          }
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 10) {
            CastWords(state: s)
            if context.isStale { OpenGo() } else { CastButtons(state: s) }
          }
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 6)
          .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
      } compactLeading: {
        GoMark(size: 24)
      } compactTrailing: {
        CastCompact(state: s)
      } minimal: {
        Image(systemName: "tv")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(LiveLook.lime)
          .accessibilityLabel(s.aloud)
      }
      .keylineTint(LiveLook.lime)
    }
    .smallBoxToo()
  }
}

extension CastAttributes.ContentState {
  /// The screen's name.
  var title: LocalizedStringKey {
    switch role {
    case "kitchen": return "screen.kitchen"
    case "customer": return "screen.customer"
    default: return "screen.nowplaying"
    }
  }

  /// "On Counter TV since 18:02".
  var place: Text {
    if since <= 0 { return Text("on.tv \(tv)") }
    return Text("on.tv.since \(tv) \(Text(started, style: .time))")
  }

  var aloud: Text { Text("\(Text(title)), \(place)") }

  /// The two screens this TV is not showing, and how each is asked for.
  var others: [(name: LocalizedStringKey, act: String)] {
    [
      ("kitchen", "change.kitchen" as LocalizedStringKey, act.kitchen),
      ("customer", "change.customer", act.customer),
      ("nowplaying", "change.nowplaying", act.nowplaying),
    ].filter { $0.0 != role }.map { ($0.1, $0.2) }
  }
}

/// The box on the Lock Screen of an iPhone and an iPad, and in StandBy.
struct CastBox: View {
  var state: CastAttributes.ContentState
  var stale = false

  private var buttons: Bool {
    guard #available(iOS 17.0, *) else { return false }
    return !state.act.stop.isEmpty || state.others.contains { !$0.act.isEmpty }
  }

  var body: some View {
    LiveBox(height: buttons ? 122 : 66) {
      VStack(spacing: 0) {
        HStack(spacing: 10) {
          GoTile(size: 34)
          CastWords(state: state)
          if stale {
            Text("stale").live(13, most: 1.2).foregroundStyle(LiveLook.muted).lineLimit(1).minimumScaleFactor(0.7)
          }
        }
        if buttons {
          Spacer(minLength: 4)
          if stale { OpenGo().frame(minHeight: 44) } else { CastButtons(state: state) }
        }
      }
    }
  }
}

private struct CastWords: View {
  var state: CastAttributes.ContentState

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(state.title).live(16, .semibold, most: 1.2).foregroundStyle(.white)
      state.place.live(13, most: 1.2).foregroundStyle(LiveLook.muted)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.65)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

private struct CastButtons: View {
  var state: CastAttributes.ContentState

  var body: some View {
    HStack(spacing: 8) {
      ForEach(Array(state.others.enumerated()), id: \.offset) { _, other in
        button(other.name, other.act, LiveLook.key)
          .accessibilityHint(Text("voice.change"))
      }
      button("stop", state.act.stop, LiveLook.stop)
        .accessibilityHint(Text("voice.stop"))
    }
  }

  private func button(_ name: LocalizedStringKey, _ act: String, _ fill: Color) -> some View {
    ActButton(act: act, fill: fill) {
      Text(name)
        .live(14, .semibold, most: 1.3)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
    }
  }
}

/// Beside the camera: a TV is on, and for the kitchen how many are ready.
struct CastCompact: View {
  var state: CastAttributes.ContentState

  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: "tv").font(.system(size: 13, weight: .semibold))
      if state.role == "kitchen", state.ready > 0 {
        Text(verbatim: "\(state.ready)").font(.system(size: 14, weight: .semibold))
      }
    }
    .foregroundStyle(LiveLook.lime)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(state.aloud)
  }
}

struct CastSmall: View {
  var state: CastAttributes.ContentState

  var body: some View {
    HStack(spacing: 8) {
      GoTile(size: 30)
      VStack(alignment: .leading, spacing: 0) {
        Text(state.title).font(.system(size: 15, weight: .semibold))
        Text(verbatim: state.tv).font(.system(size: 13)).foregroundStyle(LiveLook.muted)
      }
      Spacer(minLength: 0)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .foregroundStyle(.white)
    .padding(10)
    .activityBackgroundTint(LiveLook.box)
  }
}
