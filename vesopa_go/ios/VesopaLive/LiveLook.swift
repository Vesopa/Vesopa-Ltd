import AppIntents
import SwiftUI
import WidgetKit

/// The boxes' colours, as drawn: dark on a light phone too. iOS colours the
/// box and what is in it at different moments, and a box that followed the
/// phone was seen with white words on white (simulator, 2026-12-24). The
/// venue's own colour cannot come here (the box is drawn while Vesopa Go is
/// closed), so it is always Vesopa's lime.
enum LiveLook {
  static let box = Color(hex: 0x1B1D17)
  static let muted = Color(hex: 0xC9CDBF)
  static let faint = Color(hex: 0xB4B8AC)
  static let lime = Color(hex: 0xA5C715)
  static let onLime = Color(hex: 0x111111)
  static let amber = Color(hex: 0xF0A63A)
  static let toCome = Color(hex: 0x4A4D45)
  static let key = Color(hex: 0x33362D)
  static let stop = Color(hex: 0x6B2A2D)
}

extension Color {
  init(hex: UInt32) {
    self.init(
      red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
  }
}

/// A box on the Lock Screen, in StandBy and as a banner. iOS cuts off anything
/// over 160 high, so bigger letters stop growing there and `rows` lets go of
/// the least important words first.
struct LiveBox<Rows: View>: View {
  var height: CGFloat
  @ViewBuilder var rows: () -> Rows

  var body: some View {
    rows()
      .frame(maxWidth: .infinity)
      .frame(height: height - 28)
      .padding(.vertical, 14)
      .padding(.horizontal, 16)
      .foregroundStyle(.white)
      .dynamicTypeSize(...DynamicTypeSize.accessibility1)
      .activityBackgroundTint(LiveLook.box)
      .activitySystemActionForegroundColor(.white)
  }
}

/// Letters of a drawn size that grow with the phone's text size, up to [most].
struct LiveFont: ViewModifier {
  var size: CGFloat
  var weight: Font.Weight
  var most: CGFloat
  @ScaledMetric(relativeTo: .body) private var grown: CGFloat = 1

  func body(content: Content) -> some View {
    content.font(.system(size: size * min(grown, most), weight: weight))
  }
}

extension View {
  func live(_ size: CGFloat, _ weight: Font.Weight = .regular, most: CGFloat = 1.6) -> some View {
    modifier(LiveFont(size: size, weight: weight, most: most))
  }

  /// A number that rolls to its next value, or simply changes for somebody who
  /// asked the phone for less movement.
  func rolls(_ reduced: Bool) -> some View {
    contentTransition(reduced ? .identity : .numericText())
  }
}

extension Text {
  /// "6 minutes" becomes "6 min" where there is no room for it (iOS 18). Not
  /// for the time on a clock: that would lose its minutes.
  @ViewBuilder
  func shortensTime(_ may: Bool = true) -> some View {
    if #available(iOS 18.0, *), may {
      textVariant(.sizeDependent)
    } else {
      self
    }
  }
}

/// Time since [start] that counts by itself, with no push and no app: "6
/// minutes" from iOS 18, "6:12" before it. In a small place an hour stays in
/// minutes, "73 min", or it would not fit.
func counting(from start: Date, small: Bool = false) -> Text {
  if #available(iOS 18.0, *) {
    let fields: Set<Date.ComponentsFormatStyle.Field> = small ? [.minute] : [.hour, .minute]
    return Text(.currentDate, format: .offset(to: start, allowedFields: fields, maxFieldCount: 2, sign: .never))
  }
  return Text(timerInterval: start...start.addingTimeInterval(12 * 3600), countsDown: false)
}

/// The same, as a moment: "now", then "1 minute ago". Nil before iOS 18.
func ago(_ start: Date) -> Text? {
  guard #available(iOS 18.0, *) else { return nil }
  return Text(
    .currentDate,
    format: .reference(to: start, allowedFields: [.hour, .minute], maxFieldCount: 1, thresholdField: .day))
}

/// The four steps of an order, each a bar with its word.
struct Steps: View {
  var stage: Int
  var words = true

  static let names: [LocalizedStringKey] = ["step.0", "step.1", "step.2", "step.3"]

  var body: some View {
    HStack(alignment: .top, spacing: 6) {
      ForEach(0..<4, id: \.self) { i in
        // Paid is the end of it: nothing is still going on.
        let current = i == stage && stage < 3
        VStack(alignment: .leading, spacing: 5) {
          Capsule()
            .fill(current ? LiveLook.amber : i <= stage ? LiveLook.lime : LiveLook.toCome)
            .frame(height: 7)
          if words {
            Text(Self.names[i])
              .live(12, current ? .semibold : .medium, most: 1.4)
              .foregroundStyle(current ? .white : LiveLook.faint)
              .lineLimit(1)
              .minimumScaleFactor(0.7)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("voice.step \(stage + 1)"))
    .accessibilityValue(Text(Self.names[stage]))
  }
}

/// A button that sends a signed action to the server, from iOS 17. On iOS 16
/// (which has no buttons here), or with no action to send, there is none.
struct ActButton<Face: View>: View {
  var act: String
  var fill: Color
  @ViewBuilder var face: () -> Face

  var body: some View {
    if #available(iOS 17.0, *), !act.isEmpty {
      Button(intent: LiveActIntent(act)) {
        face()
          .lineLimit(1)
          .minimumScaleFactor(0.7)
          .frame(minHeight: 44)
          .background(fill, in: Capsule())
          .contentShape(Capsule())
      }
      .buttonStyle(.plain)
    }
  }
}

/// In the place of the buttons once a box is out of date: they would change
/// nothing that can be seen on it. A touch anywhere on the box opens Vesopa Go,
/// which puts it right.
struct OpenGo: View {
  var body: some View {
    Text("open.go")
      .live(14, .semibold, most: 1.25)
      .foregroundStyle(LiveLook.lime)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
  }
}

extension WidgetConfiguration {
  /// The Apple Watch and the car get a box of their own size (iOS 18).
  func smallBoxToo() -> some WidgetConfiguration {
    if #available(iOS 18.0, *) {
      return supplementalActivityFamilies([.small])
    } else {
      return self
    }
  }
}

/// The Lock Screen's box, or the small one on an Apple Watch or in the car.
struct ByFamily<Big: View, Small: View>: View {
  @ViewBuilder var big: () -> Big
  @ViewBuilder var small: () -> Small

  var body: some View {
    if #available(iOS 18.0, *) {
      Chosen(big: big, small: small)
    } else {
      big()
    }
  }

  @available(iOS 18.0, *)
  private struct Chosen: View {
    var big: () -> Big
    var small: () -> Small
    @Environment(\.activityFamily) private var family

    var body: some View {
      if family == .small { small() } else { big() }
    }
  }
}
