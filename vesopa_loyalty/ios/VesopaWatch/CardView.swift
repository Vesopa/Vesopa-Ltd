import SwiftUI

/// The code the till scans, as big as the screen allows, on white.
///
/// Where the build carries the poster card's pictures (CardNight and CardDay
/// in Assets.xcassets, a venue's overlay; vesopa_loyalty/tool/card_art/
/// install_looks.py), the card is the poster: the ground at night or by day
/// filling the screen, the points at the top and the code over the pitch, as
/// on the phone. Every other build has neither picture and the card below.
struct CardView: View {
  @EnvironmentObject private var store: CardStore

  var body: some View {
    if WatchPoster.available {
      // Looked at again every five minutes, so the card turns to night
      // within minutes of sunset while it is on the wrist.
      TimelineView(.periodic(from: .now, by: 300)) { context in
        PosterCardView(card: store.card, look: WatchPoster.look(at: context.date))
      }
      .venueTitle(store.card.title)
    } else {
      plain
    }
  }

  private var plain: some View {
    let card = store.card
    return ScrollView {
      VStack(spacing: 2) {
        if let data = card.qrPng, let image = UIImage(data: data) {
          Image(uiImage: image)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .padding(7)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .frame(maxWidth: 150)
            .accessibilityLabel("Your membership QR code")
        }
        Text(card.number)
          .font(.system(.title3, design: .rounded).weight(.semibold))
          .tracking(1.2)
          .monospacedDigit()
          .padding(.top, 5)
        Text("Show this at the till")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity)
    }
    .venueTitle(card.title)
  }
}

/// The poster card: the phase's picture filling the screen, the points in
/// the calm band at the top, the code on white over the pitch and the card
/// number in the plain band under it. Placed as shares of the screen, because
/// the picture's bands are (top ~14% and bottom ~20% the card's own colour,
/// the pitch about 52%–76% of the way down).
struct PosterCardView: View {
  let card: WatchCard
  let look: WatchPoster.Look

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width
      let h = geo.size.height
      let side = min(w * 0.56, h * 0.46)
      ZStack {
        look.background
        Image(look.imageName)
          .resizable()
          .scaledToFill()
          .frame(width: w, height: h)
          .clipped()
          .accessibilityHidden(true)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
          Text("\(card.points)")
            .font(.system(.headline, design: .rounded).weight(.bold))
            .monospacedDigit()
            .foregroundStyle(look.text)
          Text(card.points == 1 ? "POINT" : "POINTS")
            .font(.system(size: 10, weight: .bold))
            .tracking(1)
            .foregroundStyle(look.label)
        }
        .accessibilityElement(children: .combine)
        .position(x: w / 2, y: h * 0.22)
        if let data = card.qrPng, let image = UIImage(data: data) {
          Image(uiImage: image)
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .padding(6)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .frame(width: side, height: side)
            .position(x: w / 2, y: h * 0.6)
            .accessibilityLabel("Your membership QR code")
        }
        if !card.number.isEmpty {
          Text(card.number)
            .font(.system(.footnote, design: .rounded).weight(.semibold))
            .tracking(1)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(look.text)
            .frame(width: w * 0.8)
            .position(x: w / 2, y: h * 0.6 + side / 2 + 13)
        }
      }
    }
    .ignoresSafeArea()
  }
}

/// The poster card's two looks and when each shows. The colours are the
/// club's Wallet passes' in each phase (vesopa_server/src/venue_looks.js
/// `card`), the place is the club's ground (Pontardawe RFC, the one venue
/// whose build carries the pictures).
enum WatchPoster {
  struct Look {
    let imageName: String
    let background: Color
    let text: Color
    let label: Color
  }

  static let latitude = 51.7205
  static let longitude = -3.8547

  /// Both pictures are in this build's asset catalog.
  static let available = UIImage(named: "CardNight") != nil && UIImage(named: "CardDay") != nil

  static let night = Look(imageName: "CardNight", background: Color(hex: 0x0E0D0F), text: .white, label: Color(hex: 0xE8A3A3))
  static let day = Look(imageName: "CardDay", background: Color(hex: 0xF5F2ED), text: Color(hex: 0x3F0000), label: Color(hex: 0x8F0000))

  static func look(at date: Date) -> Look {
    SunPhase.at(date, latitude: latitude, longitude: longitude) == .night ? night : day
  }
}

/// Day or night at a place: night from sunset to sunrise, each the NOAA
/// approximation (zenith 90.833°) on the UTC calendar day. THE SAME RULE AS
/// the server's Wallet passes (vesopa_server/src/wallet_daynight.js), the
/// phone (lib/data/sun_phase.dart) and Wear OS (wear/.../SunPhase.kt), whose
/// tests pin it: 2026-12-17 sunrise 08:17 and sunset 16:05 UTC at the club.
enum SunPhase {
  case day, night

  private static let rad = Double.pi / 180

  private static let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
  }()

  private static func mod(_ x: Double, _ m: Double) -> Double {
    let r = x.truncatingRemainder(dividingBy: m)
    return r < 0 ? r + m : r
  }

  /// Sunrise or sunset on the UTC calendar day of `date`, or nil when the sun
  /// does not rise or set that day.
  static func event(_ date: Date, latitude lat: Double, longitude lon: Double, rising: Bool) -> Date? {
    let n = Double(utc.ordinality(of: .day, in: .year, for: date) ?? 1)
    let lngHour = lon / 15
    let t = n + ((rising ? 6 : 18) - lngHour) / 24
    let m = 0.9856 * t - 3.289
    let l = mod(m + 1.916 * sin(m * rad) + 0.02 * sin(2 * m * rad) + 282.634, 360)
    var ra = mod(atan(0.91764 * tan(l * rad)) / rad, 360)
    ra += (l / 90).rounded(.down) * 90 - (ra / 90).rounded(.down) * 90
    ra /= 15
    let sinDec = 0.39782 * sin(l * rad)
    let cosDec = cos(asin(sinDec))
    let cosH = (cos(90.833 * rad) - sinDec * sin(lat * rad)) / (cosDec * cos(lat * rad))
    if cosH > 1 || cosH < -1 { return nil }
    let h = (rising ? 360 - acos(cosH) / rad : acos(cosH) / rad) / 15
    let ut = mod(h + ra - 0.06571 * t - 6.622 - lngHour, 24)
    return utc.startOfDay(for: date).addingTimeInterval(ut * 3600)
  }

  static func at(_ date: Date, latitude: Double, longitude: Double) -> SunPhase {
    guard let rise = event(date, latitude: latitude, longitude: longitude, rising: true),
          let set = event(date, latitude: latitude, longitude: longitude, rising: false)
    else { return .day }
    return date >= rise && date < set ? .day : .night
  }
}

extension Color {
  /// 0xRRGGBB.
  init(hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255
    )
  }
}

/// The venue's name as the screen's title: "Pontardawe RFC" in full, made a
/// little smaller rather than cut short on a small watch (owner, 2026-10-25).
/// watchOS cuts a navigationTitle with an ellipsis, so it is drawn here.
extension View {
  func venueTitle(_ title: String) -> some View {
    toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Text(title)
          .font(.headline)
          .foregroundStyle(.tint)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
          .accessibilityAddTraits(.isHeader)
      }
    }
  }
}

/// The venue's name for the watch when no card has arrived yet. The words are
/// the Kitchen's; tool/make_venue_app.py writes each venue's own over them.
let watchVenueName: String = {
  let n = "The Vesopa Kitchen"
  return n.lowercased().hasPrefix("the ") ? String(n.dropFirst(4)) : n
}()
