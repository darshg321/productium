import SwiftUI
import Charts
import ProductiumCore

struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @Binding var showSettings: Bool
    /// The period Where Your Time Went shows (the picker under "Over Time").
    @State private var period: MetricPeriod = .week

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    // The week's finding, the Weekly Note, progress, the time breakdown with how it's known, goals,
                    // mood, and Partner.
                    VStack(alignment: .leading, spacing: 22) {
                        WeekReviewCard().id("week")
                        WeeklyNoteCard().id("note")
                        ProgressRow().id("progress")
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader("Over Time")
                            Picker("Period", selection: $period) {
                                Text("Day").tag(MetricPeriod.day)
                                Text("Week").tag(MetricPeriod.week)
                                Text("Month").tag(MetricPeriod.month)
                            }
                            .pickerStyle(.segmented)
                        }
                        .id("time")
                        WhereTimeWentCard(period: period)
                        GoalsCard().id("goals")
                        MoodTrendCard().id("mood")
                        GroupRow().id("group")
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .onChange(of: model.scrollTarget) { _, t in if let t { proxy.scrollTo(t, anchor: .top) } }
            }
            .background(Theme.background)
            .refreshable {
                // The data first (Health, calendar, the log, screen time), then the Weekly Note.
                await model.pullToRefresh()
            }
            .navigationTitle("Review")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
            }
            .navigationDestination(isPresented: $showSettings) { SettingsView() }
        }
    }
}

// MARK: - Rows that open Progress and Partner

struct ProgressRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavCardRow("Progress", subtitle: "\(model.stepProgress.thisWeek) done this week · \(model.stepProgress.toNext) to the next milestone",
                   symbol: "chart.bar.xaxis", color: .blue) {
            SkillsProgressView().navigationTitle("Progress")
        }
    }
}

struct GroupRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let groups = model.state.leaderboard.groups
        NavCardRow("Partner", subtitle: groups.isEmpty ? "Start or join a group" : groups.map(\.name).joined(separator: ", "),
                   symbol: "person.2.fill", color: .green) {
            GroupView(inSheet: false)
        }
    }
}

/// A labelled number: the label above, the number large (Health style). Nothing needs a footnote.
struct LabeledNumber: View {
    let label: String
    let value: String
    var unit: String?
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(color)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if let unit { Text(unit).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Where the time went, by period

struct WhereTimeWentCard: View {
    @Environment(AppModel.self) private var model
    let period: MetricPeriod
    @State private var drill: String?
    @State private var selected: Date?

    var body: some View {
        let cal = model.cal
        let now = Date()
        let range = range(now, cal)
        let shown = selected.flatMap { cal.dateInterval(of: period == .day ? .hour : .day, for: $0)?.intersection(with: range) } ?? range
        let whole = selected == nil ? period.range(now: now, cal: cal) : shown
        let ring = model.ring(in: shown, now: now)
        TitledCard("Where Your Time Went") {
            HStack(alignment: .top) {
                LabeledNumber(label: "Tracked", value: minutesLabel(ring.trackedMinutes), unit: "/ \(minutesLabel(Int(whole.duration / 60)))")
                LabeledNumber(label: "Untracked", value: minutesLabel(ring.untrackedMinutes))
            }
            SourceConfidenceLine(range: shown)
            let categories = ring.categories.filter { $0.minutes > 0 }.sorted { $0.minutes > $1.minutes }
            if !categories.isEmpty || selected != nil {
                TimeUseChart(period: period, range: range, now: now, selected: $selected)
                Divider()
                ForEach(categories) { category in
                    Button { drill = category.id } label: {
                        HStack(spacing: 10) {
                            IconTile(symbol: category.symbol, color: Theme.color(category: category.id, tree: model.state.categories))
                            Text(category.name)
                            Spacer()
                            Text(minutesLabel(category.minutes)).monospacedDigit().foregroundStyle(.secondary)
                            Text(share(category.minutes, of: ring.trackedMinutes + ring.untrackedMinutes))
                                .monospacedDigit().foregroundStyle(.tertiary).frame(minWidth: 38, alignment: .trailing)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .sheet(item: Binding(get: { drill.map(Drill.init) }, set: { drill = $0?.id })) { d in
            DrillSheet(id: d.id, range: shown)
        }
        .onChange(of: period) { selected = nil }
    }

    private func share(_ minutes: Int, of total: Int) -> String {
        guard total > 0 else { return "" }
        let percent = Double(minutes) * 100 / Double(total)
        return percent < 1 ? "<1%" : "\(Int(percent.rounded()))%"
    }

    private func range(_ now: Date, _ cal: Calendar) -> DateInterval {
        let r = period.range(now: now, cal: cal)
        // Before you used Productium there's no log: those days aren't Untracked, they're not counted.
        let start = max(r.start, model.trackingStart)
        return DateInterval(start: min(start, r.end), end: r.end)
    }
}

// MARK: - The Weekly Note (only once there is one)

struct WeeklyNoteCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let approvals = model.approvals.filter { $0.source == .insight }
        if model.state.review != nil || model.busy.contains(.review) || !approvals.isEmpty {
            TitledCard("Weekly Note", detail: model.state.reviewAt.map { $0.formatted(.dateTime.month(.abbreviated).day()) }) {
                if let r = model.state.review?.cleaned {
                    Text(r.headline).font(.headline).fixedSize(horizontal: false, vertical: true)
                    ForEach(r.wins + r.suggestions, id: \.self) { line in
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.state.patterns) { p in
                        Label(p.text, systemImage: "lightbulb").fixedSize(horizontal: false, vertical: true)
                    }
                } else if model.busy.contains(.review) {
                    HStack(spacing: 10) { ProgressView(); Text("Reading your week…") }
                }
                // Alarms the insight pass proposed wait here for Allow.
                ForEach(approvals) { a in ApprovalRow(approval: a) }
            }
        }
    }
}

// MARK: - Goals

struct GoalsCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let now = Date()
        TitledCard("Goals") {
            ForEach(model.goalSummaries(now: now), id: \.goal.id) { summary in
                let g = summary.goal
                let p = summary.progress
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(p.line)
                        Spacer()
                        if let n = summary.daysMet {
                            Text("\(n) of \(summary.days) days this week").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    if let goal = g.lifeGoalId.flatMap({ id in model.state.lifeGoals.first { $0.id == id } }) {
                        Label(goal.title, systemImage: "flag").font(.caption).foregroundStyle(.secondary)
                    }
                    if g.measure != .trackingGaps {
                        ProgressView(value: p.fraction).tint(g.direction == .atMost ? (p.met ? .green : .orange) : (p.met ? .green : .blue))
                    }
                }
            }
            let suggestions = model.goalSuggestions(now: now)
            if !suggestions.isEmpty {
                Divider()
                Text("Suggested").font(.subheadline.weight(.semibold))
                ForEach(suggestions) { s in
                    HStack {
                        Text("\(s.title) \(s.direction == .atMost ? "under" : "at least") \(minutesLabel(s.target, .long)) a \(s.period.rawValue)")
                            .font(.subheadline)
                        Spacer()
                        Button("Add") { model.addGoal(s) }.buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

struct MoodTrendCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cal = model.cal
        let today = cal.startOfDay(for: Date())
        let from = cal.date(byAdding: .day, value: -29, to: today) ?? today
        let grouped = Dictionary(grouping: model.state.moods.filter { $0.at >= from }) { cal.startOfDay(for: $0.at) }
        let days = grouped.sorted { $0.key < $1.key }
        if !days.isEmpty {
            TitledCard("Mood", detail: "Daily average · last 30 days") {
                Chart(days, id: \.key) { day, ratings in
                    let average = Double(ratings.reduce(0) { $0 + $1.mood }) / Double(ratings.count)
                    LineMark(x: .value("Day", day), y: .value("Mood", average))
                    PointMark(x: .value("Day", day), y: .value("Mood", average))
                }
                .foregroundStyle(Color.purple)
                .chartYScale(domain: 1.0...5.0)
                .chartXScale(domain: from...(cal.date(byAdding: .day, value: 1, to: today) ?? today))
                .chartYAxis { AxisMarks(position: .leading, values: [1, 2, 3, 4, 5]) }
                .frame(height: 150)
                Text("1 = low mood · 5 = high mood").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
