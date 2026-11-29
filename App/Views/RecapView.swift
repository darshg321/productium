import SwiftUI
import Charts
import ProductiumCore

struct RecapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var recap: WeekRecap?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if let recap {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(recap.start.formatted(.dateTime.month(.abbreviated).day()) + " – " +
                             (recap.end - 1).formatted(.dateTime.month(.abbreviated).day()))
                            .font(.subheadline).foregroundStyle(.secondary)
                        totals(recap)
                        work(recap)
                        sleep(recap)
                        categories(recap)
                        scrolling(recap)
                        mood(recap)
                        comparison(recap)
                        note
                    }
                    .padding(16)
                } else if loaded {
                    ContentUnavailableView("No Week to Review Yet", systemImage: "chart.bar")
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .background(Theme.background)
            .navigationTitle("Your Week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { recap = await model.weekRecap(); loaded = true }
    }

    private func totals(_ r: WeekRecap) -> some View {
        let asked = r.days.reduce(0) { $0 + $1.score.askedMinutes }
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            StatTile(title: "Tracked", symbol: "clock", color: .green, value: minutesLabel(r.trackedMinutes))
            StatTile(title: "Work / planned", symbol: "book", color: .blue,
                     value: minutesLabel(r.workMinutes) + " / " + minutesLabel(asked))
            StatTile(title: "Focused share", symbol: "scope", color: .teal,
                     value: r.focusShare.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–")
            StatTile(title: "Sleep / night", symbol: "bed.double", color: Theme.sleep, value: r.sleepPerNight.map(minutesLabel) ?? "–")
            StatTile(title: "Wake-time spread", symbol: "sunrise", color: .orange, value: r.wakeVariation.map(minutesLabel) ?? "–")
            StatTile(title: "Scrolling", symbol: "hourglass", color: .pink, value: minutesLabel(r.scrollingMinutes))
            StatTile(title: "Deadlines met", symbol: "flag", color: .purple, value: "\(r.deadlinesMet) / \(r.deadlinesDue)")
        }
    }

    private func work(_ r: WeekRecap) -> some View {
        TitledCard("Work vs Planned", detail: "Minutes per day") {
            Chart(r.days) { day in
                BarMark(x: .value("Day", weekday(day.id)), y: .value("Minutes", day.score.workMinutes))
                    .position(by: .value("Series", "Work")).foregroundStyle(by: .value("Series", "Work"))
                BarMark(x: .value("Day", weekday(day.id)), y: .value("Minutes", day.score.askedMinutes))
                    .position(by: .value("Series", "Planned")).foregroundStyle(by: .value("Series", "Planned"))
            }
            .chartForegroundStyleScale(["Work": Color.blue, "Planned": Color.gray.opacity(0.45)])
            .frame(height: 150)
        }
    }

    @ViewBuilder private func sleep(_ r: WeekRecap) -> some View {
        let measured = r.days.filter { $0.night != nil }
        if !measured.isEmpty {
            TitledCard("Sleep", detail: "By wake day") {
                Chart(measured) { day in
                    if let night = day.night {
                        BarMark(x: .value("Day", weekday(day.id)), yStart: .value("Bed", night.start.timeIntervalSince(day.id) / 3600),
                                yEnd: .value("Wake", night.end.timeIntervalSince(day.id) / 3600))
                            .foregroundStyle(Theme.sleep)
                            .accessibilityLabel(Text("\(weekday(day.id)), \(night.start.hm) to \(night.end.hm)"))
                    }
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        if let hour = value.as(Double.self) {
                            AxisValueLabel { Text("\((Int(hour) + 24) % 24):00") }
                        }
                    }
                }
                .frame(height: 150)
                ForEach(measured) { day in
                    if let night = day.night { LabeledNumber(label: weekday(day.id), value: "\(night.start.hm) – \(night.end.hm)") }
                }
            }
        }
    }

    private func categories(_ r: WeekRecap) -> some View {
        let tree = model.state.categories
        return TitledCard("Where the Time Went", detail: "Minutes per day") {
            Chart(r.days) { day in
                ForEach(day.categories.keys.sorted(), id: \.self) { id in
                    BarMark(x: .value("Day", weekday(day.id)), y: .value("Minutes", day.categories[id] ?? 0))
                        .foregroundStyle(by: .value("Category", tree.node(id)?.name ?? id))
                }
            }
            .frame(height: 170)
        }
    }

    private func scrolling(_ r: WeekRecap) -> some View {
        TitledCard("Scrolling", detail: "Minutes per day · line = taper limit") {
            Chart(r.days) { day in
                BarMark(x: .value("Day", weekday(day.id)), y: .value("Minutes", day.score.scrollingMinutes))
                    .foregroundStyle(Color.pink.opacity(0.65))
                if let limit = day.scrollLimit {
                    LineMark(x: .value("Day", weekday(day.id)), y: .value("Limit", limit))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4])).foregroundStyle(.orange)
                }
            }
            .frame(height: 140)
        }
    }

    @ViewBuilder private func mood(_ r: WeekRecap) -> some View {
        if r.mood != nil {
            TitledCard("Mood", detail: "Daily average / 5") {
                Chart(r.days) { day in
                    if let mood = day.mood {
                        PointMark(x: .value("Day", weekday(day.id)), y: .value("Mood", mood)).foregroundStyle(.purple)
                    }
                }
                .chartYScale(domain: 1.0...5.0)
                .frame(height: 115)
            }
        }
    }

    private func comparison(_ r: WeekRecap) -> some View {
        TitledCard("Compared with the Previous 4 Weeks", detail: "Previous values scaled to one week") {
            LabeledNumber(label: "Work", value: comparison(r.workMinutes, r.usualWorkMinutes))
            LabeledNumber(label: "Scrolling", value: comparison(r.scrollingMinutes, r.usualScrollingMinutes))
        }
    }

    @ViewBuilder private var note: some View {
        if let note = model.state.review?.cleaned {
            TitledCard("Weekly Note") {
                Text(note.headline).font(.headline)
                ForEach(Array((note.wins + note.suggestions).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.subheadline)
                }
            }
        }
    }

    private func comparison(_ now: Int, _ usual: Int?) -> String {
        "\(minutesLabel(now)) vs \(usual.map(minutesLabel) ?? "–")"
    }

    private func weekday(_ day: Date) -> String { day.formatted(.dateTime.weekday(.abbreviated)) }
}
