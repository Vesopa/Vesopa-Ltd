import ActivityKit
import SwiftUI
import WidgetKit

/// The live card in all its places. A tap anywhere opens the order.
struct DropLiveCard: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: DropOrderAttributes.self) { context in
      let card = OrderCard(context)
      LockScreenCard(card: card)
        .activityBackgroundTint(Look.ink)
        .activitySystemActionForegroundColor(Look.white)
        .widgetURL(card.url)
    } dynamicIsland: { context in
      let card = OrderCard(context)
      return DynamicIsland {
        // iOS keeps the middle of the first row for the camera, and a
        // restaurant's name is too long to stand beside it: it goes under.
        DynamicIslandExpandedRegion(.leading) {
          OrderTile(card: card, size: 28)
            .padding(.leading, 4)
            .accessibilityHidden(true)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(verbatim: card.called)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Look.soft)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minHeight: 28)
            .padding(.trailing, 4)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        DynamicIslandExpandedRegion(.bottom) {
          IslandCard(card: card)
        }
      } compactLeading: {
        Image(systemName: card.service)
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(card.tint)
          .padding(.leading, 2)
          .accessibilityLabel(Text(verbatim: card.spokenOrder))
      } compactTrailing: {
        IslandProgress(card: card)
      } minimal: {
        StageRing(card: card)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: card.spoken))
      }
      .widgetURL(card.url)
      .keylineTint(card.tint)
    }
  }
}

/// On the Lock Screen of an iPhone and an iPad, in StandBy, and as a banner on
/// a phone with no Dynamic Island.
private struct LockScreenCard: View {
  let card: OrderCard

  var body: some View {
    // The first that fits. iOS cuts off anything over 160 high, so with bigger
    // letters the least important words go first.
    ViewThatFits(in: .vertical) {
      rows(detail: 2)
      rows(detail: 1)
      rows(detail: 0)
    }
    .frame(maxWidth: .infinity)
    .frame(height: 132)
    .padding(.vertical, 14)
    .padding(.horizontal, 16)
    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: card.spoken))
  }

  private func rows(detail lines: Int) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        OrderTile(card: card, size: 28)
        Text(verbatim: card.restaurant)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Look.white)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
        Spacer(minLength: 8)
        Text(verbatim: card.called)
          .font(.footnote)
          .foregroundStyle(Look.soft)
          .lineLimit(1)
          .fixedSize()
      }
      Spacer(minLength: 6)
      Text(verbatim: card.headline)
        .font(.title3.weight(.bold))
        .foregroundStyle(Look.white)
        .lineLimit(1)
        .minimumScaleFactor(0.65)
      if lines > 0, !card.detail.isEmpty {
        Text(verbatim: card.detail)
          .font(.subheadline)
          .foregroundStyle(Look.soft)
          .lineLimit(lines)
          .minimumScaleFactor(0.85)
          .padding(.top, 1)
      }
      Spacer(minLength: 8)
      StageBar(card: card)
    }
  }
}

/// The Dynamic Island held open, under the camera.
private struct IslandCard: View {
  let card: OrderCard

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(verbatim: card.restaurant)
        .font(.caption.weight(.semibold))
        .foregroundStyle(Look.soft)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      Text(verbatim: card.headline)
        .font(.headline)
        .foregroundStyle(Look.white)
        .lineLimit(1)
        .minimumScaleFactor(0.65)
      if !card.detail.isEmpty {
        Text(verbatim: card.detail)
          .font(.footnote)
          .foregroundStyle(Look.soft)
          .lineLimit(1)
          .minimumScaleFactor(0.75)
      }
      StageBar(card: card)
        .padding(.top, 8)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    // Its own height, or iOS squeezes the letters rather than the gaps.
    .fixedSize(horizontal: false, vertical: true)
    .padding(.horizontal, 6)
    .padding(.top, 4)
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: "\(card.restaurant). \(card.spokenState)"))
  }
}

/// Beside the camera: how far along, or how it ended.
private struct IslandProgress: View {
  let card: OrderCard

  var body: some View {
    Group {
      if let mark = card.mark {
        Image(systemName: mark)
          .font(.system(size: 14, weight: .bold))
          .foregroundStyle(card.tint)
      } else {
        StageBar(card: card, height: 7, gap: 2)
          .frame(width: CGFloat(card.stages) * 9)
      }
    }
    .padding(.trailing, 2)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: card.spokenState))
  }
}
