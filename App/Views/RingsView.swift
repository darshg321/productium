import SwiftUI
import ProductiumCore

// v1.3 Part D: three rings drawn like Activity's: Work (red), Tracked (green), Limit (cyan; orange then red as it fills,
// since it's good when it's not closed). Thick, nearly touching, each arc shaded along its length with a darker
// second lap past 100%. Each ring has its word and number beside it (never colour alone).

enum RingStyle {
    static let work = Color(red: 0.98, green: 0.07, blue: 0.31)
    static let tracked = Color(red: 0.45, green: 0.85, blue: 0.0)
    static func limit(_ p: Double) -> Color { p >= 1 ? .red : p >= 0.8 ? .orange : Color(red: 0.0, green: 0.78, blue: 0.9) }
}

struct ActivityRings: View {
    let rings: DayRings
    var lineWidth: CGFloat = 16

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height)
            let step = lineWidth + max(1.5, lineWidth * 0.08)
            ZStack {
                RingArc(progress: rings.work, color: RingStyle.work, lineWidth: lineWidth).frame(width: w, height: w)
                RingArc(progress: rings.tracked, color: RingStyle.tracked, lineWidth: lineWidth).frame(width: w - 2 * step, height: w - 2 * step)
                RingArc(progress: rings.limit, color: RingStyle.limit(rings.limit), lineWidth: lineWidth)
                    .frame(width: w - 4 * step, height: w - 4 * step)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Work \(rings.workLabel). Tracked \(rings.trackedLabel), \(rings.trackedSubtitle). Limit \(rings.limitLabel).")
    }
}

struct RingArc: View {
    let progress: Double
    let color: Color
    let lineWidth: CGFloat

    var body: some View {
        let p = max(0, progress)
        let first = min(1, p)
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: lineWidth)
            if p > 0 {
                Circle().trim(from: 0, to: max(0.001, first))
                    .stroke(AngularGradient(colors: [color.opacity(0.75), color], center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(360 * max(0.01, first))),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if p > 1 {
                Circle().trim(from: 0, to: max(0.001, min(1, p - 1)))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .brightness(-0.12)
                    .rotationEffect(.degrees(-90))
                    .shadow(color: .black.opacity(0.35), radius: lineWidth * 0.15)
            }
        }
        .padding(lineWidth / 2)
    }
}
