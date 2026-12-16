import SwiftUI

struct DayGridLayout {
    let span: DateInterval
    let hourHeight: CGFloat
    let gutter: CGFloat
    let width: CGFloat

    func y(_ date: Date) -> CGFloat {
        CGFloat(min(max(date.timeIntervalSince(span.start), 0), span.duration) / 3600) * hourHeight
    }

    func height(_ start: Date, _ end: Date) -> CGFloat { max(0, y(end) - y(start) - 2) }
    func x(_ actual: Bool) -> CGFloat { gutter + (actual ? width : 0) }

    static func lanes<T: Identifiable>(_ entries: [T], start: KeyPath<T, Date>, end: KeyPath<T, Date>) -> [T.ID: (lane: Int, of: Int)] {
        var result: [T.ID: (lane: Int, of: Int)] = [:]
        var group: [(T.ID, Int)] = []
        var ends: [Date] = []
        func flush() {
            for (id, lane) in group { result[id] = (lane, ends.count) }
            group.removeAll()
            ends.removeAll()
        }
        for entry in entries.sorted(by: { ($0[keyPath: start], $1[keyPath: end]) < ($1[keyPath: start], $0[keyPath: end]) }) {
            let from = entry[keyPath: start], to = entry[keyPath: end]
            if ends.allSatisfy({ $0 <= from }) { flush() }
            let lane = ends.firstIndex { $0 <= from } ?? ends.count
            if lane == ends.count { ends.append(to) } else { ends[lane] = to }
            group.append((entry.id, lane))
        }
        flush()
        return result
    }
}

struct DayGrid<Blocks: View>: View {
    let span: DateInterval
    let now: Date
    let hourHeight: CGFloat
    let gutter: CGFloat
    var spacing: CGFloat = 12
    @ViewBuilder let blocks: (DayGridLayout) -> Blocks

    var body: some View {
        VStack(spacing: spacing) {
            HStack(spacing: 0) {
                Text("Planned").frame(maxWidth: .infinity)
                Text("What happened").frame(maxWidth: .infinity)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, gutter)
            GeometryReader { geo in
                let layout = DayGridLayout(span: span, hourHeight: hourHeight, gutter: gutter,
                                           width: max(0, (geo.size.width - gutter) / 2))
                ZStack(alignment: .topLeading) {
                    ForEach(0...Int(span.duration / 3600), id: \.self) { hour in
                        let date = span.start.addingTimeInterval(Double(hour) * 3600)
                        HStack(spacing: 6) {
                            Text(Calendar.current.component(.hour, from: date) == 12 ? "Noon" : date.formatted(.dateTime.hour()))
                                .font(.caption2).foregroundStyle(.secondary).frame(width: gutter - 10, alignment: .trailing)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            Rectangle().fill(Color(.separator)).frame(height: 0.5)
                        }
                        .frame(height: 12)
                        .padding(.top, max(0, layout.y(date) - 6))
                    }
                    blocks(layout)
                    if now >= span.start && now < span.end {
                        HStack(spacing: 0) {
                            Circle().fill(.red).frame(width: 9, height: 9)
                            Rectangle().fill(.red).frame(height: 1.5)
                        }
                        .offset(x: gutter - 5, y: layout.y(now) - 4.5)
                        .allowsHitTesting(false)
                    }
                }
            }
            .frame(height: CGFloat(span.duration / 3600) * hourHeight)
            // Scroll targets, one per hour at its place on the grid. Outside the GeometryReader: inside it every id
            // resolved to the grid's top, so Schedule always opened at midnight.
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    ForEach(0..<max(1, Int(span.duration / 3600)), id: \.self) { hour in
                        Color.clear.frame(height: hourHeight).id(hour)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }
}
