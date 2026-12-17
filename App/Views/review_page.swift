import SwiftUI
import Charts
import ProductiumCore

// v2.0 §5.8: Review is one page that answers three questions.

/// 1. Am I on pace? The next 14 days of load against the budget, and each deadline's runway.
struct PaceCard: View {
    @Environment(AppModel.self) private var model
    let page: ReviewPage

    var body: some View {
        TitledCard("Am I on Pace?") {
            Text(page.paceLine).font(.headline).fixedSize(horizontal: false, vertical: true)
            if page.load.contains(where: { $0.share > 0 }) {
                Chart(page.load, id: \.day) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Minutes", d.share))
                        .foregroundStyle(d.isStretched ? Color.orange : Color.blue)
                    RuleMark(xStart: .value("Day", d.day, unit: .day), xEnd: .value("Day", d.day.addingTimeInterval(86400), unit: .day),
                             y: .value("A usual day", d.cap))
                        .foregroundStyle(Color.secondary.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .frame(height: 140)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                Text("Minutes asked each day; the dashed line is what a usual day takes.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(page.runways) { r in
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(r.line).font(.subheadline).foregroundStyle(r.short > 0 ? Color.orange : Color.secondary)
                }
            }
            if page.runways.isEmpty { Text("No deadlines ahead.").font(.subheadline).foregroundStyle(.secondary) }
        }
    }
}

/// 2. Where did the time go, and is it improving? This week beside last, each course on its own row, required
/// against open work, what's tracked, and the weeks since you started.
struct TimeWentCard: View {
    let page: ReviewPage
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Wide enough for "55 hr 51 min" in caption type, growing with it.
    @ScaledMetric(relativeTo: .caption) private var beforeWidth: CGFloat = 84

    var body: some View {
        TitledCard("Where Did the Time Go?", detail: "Last 7 days") {
            // One line a row under a "Week Before" header: a 70 pt column wrapped "32 hr / 30 min" onto two lines and
            // needed a footnote to say what it was. Accessibility sizes stack each row instead.
            if typeSize.isAccessibilitySize {
                ForEach(page.groups) { g in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.group.title).font(.subheadline.weight(.semibold))
                        Text(Levels.hours(g.minutes)).font(.subheadline).monospacedDigit()
                        if g.previous > 0 {
                            Text("\(Levels.hours(g.previous)) the week before").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                HStack {
                    Spacer()
                    Text("Week Before").frame(width: beforeWidth, alignment: .trailing)
                }
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
                ForEach(page.groups) { g in
                    HStack(spacing: 12) {
                        Text(g.group.title).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Levels.hours(g.minutes)).monospacedDigit().lineLimit(1).fixedSize()
                        Text(change(g.minutes, g.previous)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(width: beforeWidth, alignment: .trailing)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(g.previous > 0
                        ? "\(g.group.title), \(Levels.hours(g.minutes)), \(Levels.hours(g.previous)) the week before"
                        : "\(g.group.title), \(Levels.hours(g.minutes))")
                }
            }
            if !page.courses.isEmpty {
                Divider()
                Text("Courses").font(.subheadline.weight(.semibold))
                ForEach(page.courses) { c in
                    HStack {
                        Text(c.name).lineLimit(1)
                        Spacer()
                        Text("class \(Levels.hours(c.classMinutes)) · study \(Levels.hours(c.studyMinutes)) · \(Levels.hours(c.total))")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
            Divider()
            HStack {
                LabeledNumber(label: "Required", value: Levels.hours(page.required))
                LabeledNumber(label: "Open Work", value: Levels.hours(page.open))
            }
            HStack {
                LabeledNumber(label: "Tracked", value: Levels.hours(page.tally.tracked))
                LabeledNumber(label: "Unlabelled", value: Levels.hours(page.tally.unlabelled))
                LabeledNumber(label: "Still Open", value: Levels.hours(page.tally.open), color: page.tally.open > 0 ? .orange : .primary)
            }
        }
    }

    private func change(_ now: Int, _ before: Int) -> String {
        before == 0 ? "–" : Levels.hours(before)
    }
}

struct TrendsCard: View {
    let page: ReviewPage

    var body: some View {
        if page.weeks.count >= 2 {
            TitledCard("Is It Improving?", detail: "By week") {
                Chart(page.weeks) { w in
                    LineMark(x: .value("Week", w.start, unit: .weekOfYear), y: .value("Hours", Double(w.work) / 60), series: .value("Kind", "Work"))
                        .foregroundStyle(by: .value("Kind", "Work"))
                    LineMark(x: .value("Week", w.start, unit: .weekOfYear), y: .value("Hours", Double(w.unproductive) / 60), series: .value("Kind", "Unproductive"))
                        .foregroundStyle(by: .value("Kind", "Unproductive"))
                    LineMark(x: .value("Week", w.start, unit: .weekOfYear), y: .value("Hours", Double(w.sleep) / 60), series: .value("Kind", "Sleep a night"))
                        .foregroundStyle(by: .value("Kind", "Sleep a night"))
                }
                .chartForegroundStyleScale(["Work": Color.blue, "Unproductive": Color.orange, "Sleep a night": Color.indigo])
                .frame(height: 170)
                let moods = page.weeks.compactMap { w in w.mood.map { (w.start, $0) } }
                if moods.count >= 2 {
                    Chart(moods, id: \.0) { week, mood in
                        LineMark(x: .value("Week", week, unit: .weekOfYear), y: .value("Mood", mood))
                        PointMark(x: .value("Week", week, unit: .weekOfYear), y: .value("Mood", mood))
                    }
                    .foregroundStyle(Color.purple)
                    .chartYScale(domain: 1.0...5.0)
                    .frame(height: 90)
                    Text("Mood, weekly average (1 low · 5 high)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 3. What did we learn? At most three findings, each with its evidence and one Apply button that changes a named
/// setting (listed in What Productium Thinks, where it can be reverted).
struct FindingsCard: View {
    @Environment(AppModel.self) private var model
    let page: ReviewPage

    var body: some View {
        let approvals = model.approvals.filter { $0.source == .insight }
        TitledCard("What Did We Learn?", detail: model.state.reviewAt.map { $0.formatted(.dateTime.month(.abbreviated).day()) }) {
            if model.busy.contains(.review) {
                HStack(spacing: 10) { ProgressView(); Text("Reading your week…") }
            } else if page.findings.isEmpty && approvals.isEmpty {
                Text(model.state.reviewAt == nil ? "After a week of tracking, what your numbers show appears here, each with one change you can apply."
                     : "Nothing this week that calls for a change.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(page.findings.prefix(3).enumerated()), id: \.element.id) { i, f in
                if i > 0 { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    Text(f.text).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    ForEach(f.evidence, id: \.self) { e in
                        Label(e, systemImage: "circle.fill").labelStyle(.titleOnly).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 16) {
                        Button(ReviewFindings.applyTitle(f, goals: model.state.goals, items: model.state.items)) {
                            withAnimation { model.applyFinding(f.id) }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Not This") { withAnimation { model.dismissFinding(f.id) } }.buttonStyle(.borderless)
                    }
                    .font(.subheadline)
                }
            }
            // Alarms the weekly pass proposed wait here for Allow.
            ForEach(approvals) { a in ApprovalRow(approval: a) }
        }
    }
}

/// Time by source: what you told, what was measured, what was assumed, and what's unknown.
struct SourceConfidenceLine: View {
    @Environment(AppModel.self) private var model
    let range: DateInterval

    var body: some View {
        let c = model.coverage(in: range, now: Date())
        Text("Told \(minutesLabel(c.told)) · Measured \(minutesLabel(c.measured)) · Assumed \(minutesLabel(c.assumed)) · Unknown \(minutesLabel(c.unknown))")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
