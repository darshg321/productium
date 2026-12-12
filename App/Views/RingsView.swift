import SwiftUI
import ProductiumCore

// v2.0: one ring, today's budget (the Tracked ring is gone). An arc drawn like Activity's: shaded along its length,
// with a darker second lap past 100%. It always has its words and number beside it (never colour alone).

enum RingStyle {
    static let work = Color(red: 0.98, green: 0.07, blue: 0.31)
    static let tracked = Color(red: 0.45, green: 0.85, blue: 0.0)
    static func limit(_ p: Double) -> Color { p >= 1 ? .red : p >= 0.8 ? .orange : Color(red: 0.0, green: 0.78, blue: 0.9) }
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
