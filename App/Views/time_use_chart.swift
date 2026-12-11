import SwiftUI
import Charts
import ProductiumCore

struct TimeUseChart: View {
    @Environment(AppModel.self) private var model
    let period: MetricPeriod
    let range: DateInterval
    let now: Date
    @Binding var selected: Date?

    private var unit: Calendar.Component { period == .day ? .hour : .day }
    private var axisStep: Int { period == .day ? 6 : period == .week ? 1 : 7 }
    private var barWidth: MarkDimension { period == .day ? .ratio(0.55) : period == .week ? .ratio(0.45) : .automatic }
    private var topRadius: CGFloat { period == .week ? 12 : 8 }
    private var bottomRadius: CGFloat { period == .week ? 8 : 3 }

    var body: some View {
        let key = "\(period.rawValue)|\(range.start.timeIntervalSince1970)|\(range.end.timeIntervalSince1970)"
        let chartBars = model.memo("timeUseBars", now: now, extra: key) { bars() }
        let groups = Band.allCases.filter { band in chartBars.contains { $0.band == band } }
        Text(selected.map { period == .day ? $0.formatted(.dateTime.hour()) : $0.formatted(.dateTime.weekday(.wide).day().month()) }
             ?? (period == .day ? "Time by Hour" : "Time by Day"))
            .font(.subheadline.weight(.semibold))
        Chart(chartBars) { bar in
            BarMark(x: .value("Time", bar.start, unit: unit), y: .value("Minutes", bar.minutes), width: barWidth, stacking: .standard)
                .foregroundStyle(selected == nil || selected == bar.start ? bar.band.color : Color(.systemGray4))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: bar.isTop ? topRadius : 0, bottomLeadingRadius: bar.isBottom ? bottomRadius : 0,
                                                  bottomTrailingRadius: bar.isBottom ? bottomRadius : 0, topTrailingRadius: bar.isTop ? topRadius : 0,
                                                  style: .continuous))
        }
        .chartXScale(domain: range.start...range.end)
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let frame = proxy.plotFrame,
                              let date = proxy.value(atX: location.x - geo[frame].origin.x, as: Date.self),
                              let bucket = model.cal.dateInterval(of: unit, for: date)?.start,
                              chartBars.contains(where: { $0.start == bucket }) else { selected = nil; return }
                        var instant = Transaction()
                        instant.disablesAnimations = true
                        withTransaction(instant) { selected = selected == bucket ? nil : bucket }
                    }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: unit, count: axisStep)) { value in
                if value.as(Date.self).map({ $0 < range.end }) == true {
                    AxisGridLine()
                    switch period {
                    case .day: AxisValueLabel(format: .dateTime.hour())
                    case .week: AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    case .month: AxisValueLabel(format: .dateTime.day(), centered: true)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                if let minutes = value.as(Int.self) { AxisValueLabel { Text(minutesLabel(minutes)) } }
            }
        }
        .frame(height: 176)
        .accessibilityLabel(period == .day ? "Time by hour" : "Time by day")
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 83), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(groups, id: \.self) { band in
                Label {
                    Text(band.rawValue)
                } icon: {
                    Circle().fill(band.color).frame(width: 8, height: 8)
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func bars() -> [Bar] {
        let cal = model.cal
        let state = model.state
        let tree = state.categories
        let slices = state.past(in: range, now: now, calendar: cal)
        var totals: [Date: [Band: TimeInterval]] = [:]
        for slice in slices {
            let band = Band(category: slice.category, tree: tree)
            var cursor = slice.start
            while cursor < slice.end, let bucket = cal.dateInterval(of: unit, for: cursor), bucket.end > cursor {
                let end = min(slice.end, bucket.end)
                totals[bucket.start, default: [:]][band, default: 0] += end.timeIntervalSince(cursor)
                cursor = end
            }
        }
        return totals.keys.sorted().flatMap { date in
            let stack = Band.allCases.compactMap { band in
                let minutes = Int(((totals[date]?[band] ?? 0) / 60).rounded())
                return minutes > 0 ? Bar(start: date, band: band, minutes: minutes) : nil
            }
            return stack.enumerated().map { i, bar in
                var bar = bar
                bar.isTop = i == stack.count - 1
                bar.isBottom = i == 0
                return bar
            }
        }
    }

    private struct Bar: Identifiable {
        let start: Date
        let band: Band
        let minutes: Int
        var isTop = false
        var isBottom = false
        var id: String { "\(start.timeIntervalSinceReferenceDate)|\(band.rawValue)" }
    }

    private enum Band: String, CaseIterable, Hashable {
        case productive = "Productive", essential = "Essentials", rest = "Rest", unproductive = "Unproductive"
        case sleep = "Sleep", untracked = "Untracked"

        init(category: CategoryID, tree: CategoryTree) {
            if category == CategoryTree.untracked { self = .untracked }
            else if tree.isUnder(category, CategoryTree.sleep) { self = .sleep }
            else {
                switch tree.group(category) {
                case .productive: self = .productive
                case .essential: self = .essential
                case .unproductive: self = .unproductive
                default: self = .rest
                }
            }
        }

        var color: Color {
            switch self {
            case .productive: return .blue
            case .essential: return .teal
            case .rest: return .mint
            case .unproductive: return .orange
            case .sleep: return Theme.sleep
            case .untracked: return Color(.systemGray3)
            }
        }
    }
}
