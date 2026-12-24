import SwiftUI

/// Vesopa Go's mark, drawn: the Vesopa V breaking out of its orbit, from
/// tool/make_icons.py's geometry (logo.svg's three shapes on a 100 square).
struct GoMark: View {
  var size: CGFloat

  var body: some View {
    ZStack {
      Orbit()
        .stroke(.white, style: StrokeStyle(lineWidth: size * 0.05, lineCap: .round))
      Dot().fill(Color(red: 165 / 255, green: 199 / 255, blue: 21 / 255))
      Strokes(which: .lime).fill(Color(red: 165 / 255, green: 199 / 255, blue: 21 / 255))
      Strokes(which: .white).fill(.white)
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }

  /// The orbit, open at the upper right where the V's arm leaves it.
  private struct Orbit: Shape {
    func path(in r: CGRect) -> Path {
      var p = Path()
      p.addArc(
        center: CGPoint(x: r.midX, y: r.midY), radius: r.width * 0.41,
        startAngle: .degrees(-14), endAngle: .degrees(-62), clockwise: false)
      return p
    }
  }

  private struct Dot: Shape {
    func path(in r: CGRect) -> Path {
      let k = r.width / 100
      return Path(ellipseIn: CGRect(x: r.minX + 64.3 * k, y: r.minY + 8.8 * k, width: 10 * k, height: 10 * k))
    }
  }

  private struct Strokes: Shape {
    enum Which { case lime, white }
    let which: Which

    private static let left: [(CGFloat, CGFloat)] = [(9.95, 0), (0, 0), (18.01, 33.09), (27.96, 33.09)]
    private static let upper: [(CGFloat, CGFloat)] = [(27.4, 16.54), (37.35, 16.54), (46.35, 0), (36.4, 0)]
    private static let lower: [(CGFloat, CGFloat)] = [(27.4, 16.54), (18.39, 33.09), (28.34, 33.09), (37.35, 16.54)]

    func path(in r: CGRect) -> Path {
      let k = r.width / 100
      var p = Path()
      for shape in which == .lime ? [Self.left, Self.upper] : [Self.lower] {
        p.addLines(shape.map { CGPoint(x: r.minX + (9.5 + $0.0 * 1.78) * k, y: r.minY + (22 + $0.1 * 1.78) * k) })
        p.closeSubpath()
      }
      return p
    }
  }
}

/// The mark on its dark tile, as Vesopa Go's icon.
struct GoTile: View {
  var size: CGFloat

  var body: some View {
    GoMark(size: size * 0.77)
      .frame(width: size, height: size)
      .background(
        Color(red: 16 / 255, green: 19 / 255, blue: 10 / 255),
        in: RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
      .accessibilityHidden(true)
  }
}
