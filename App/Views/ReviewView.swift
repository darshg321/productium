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
                    // v2.0 §5.8: one page, three questions: am I on pace, where did the time go (and is it improving),
                    // and what did we learn. Then Goals and Partner.
                    let page = model.reviewPage(now: Date())
                    VStack(alignment: .leading, spacing: 22) {
                        PaceCard(page: page).id("week")
                        TimeWentCard(page: page).id("where")
                        TrendsCard(page: page).id("mood")
                        FindingsCard(page: page).id("note")
                        AutopilotCard()
                        SeasonCard()
                        ShareWeekButton()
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
                        GroupRow().id("group")
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .onChange(of: model.scrollTarget) { _, t in if let t { proxy.scrollTo(t, anchor: .top) } }
            }
            .background(Theme.background)
            .refreshable {
                // The data first (Health, calendar, the log, screen time), then the weekly review's findings.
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
        let overall = model.overallLevel
        NavCardRow("Goals", subtitle: "Level \(overall.level) · \(Levels.hours(overall.minutes)) worked · \(model.skills.count) goal\(model.skills.count == 1 ? "" : "s")",
                   symbol: "flag.fill", color: .blue) {
            SkillsProgressView().navigationTitle("Goals")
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

/// v2.1 §11.1: how often autopilot had it right when the daily check asked, this month and per source.
struct AutopilotCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let since = Date().addingTimeInterval(-30 * 86400)
        if let line = RealityChecks.line(model.state.checks, since: since) {
            TitledCard("Autopilot") {
                Text(line).font(.subheadline)
                let by = RealityChecks.accuracy(model.state.checks, since: since).bySource
                ForEach(by.keys.sorted(), id: \.self) { s in
                    LabeledContent(RealityChecks.Source(rawValue: s)?.title.capitalized ?? s, value: "\(by[s]!.right) of \(by[s]!.total)")
                        .font(.footnote)
                }
            }
        }
    }
}
