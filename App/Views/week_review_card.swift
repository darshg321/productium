import SwiftUI
import ProductiumCore

/// v1.8 §7: one useful finding, what got better or harder, and one optional change to try (followed up next week).
struct WeekReviewCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = model.weekSummary
        VStack(alignment: .leading, spacing: 12) {
            TitledCard("This Week", detail: "\(s.range.start.formatted(.dateTime.month(.abbreviated).day()))–\(s.range.end.addingTimeInterval(-1).formatted(.dateTime.month(.abbreviated).day()))") {
                Text(s.finding.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text(s.finding.detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Text("Based on \(s.finding.evidence).").font(.caption).foregroundStyle(.secondary)
                if let gaps = s.gaps { Label(gaps, systemImage: "questionmark.circle").font(.caption).foregroundStyle(.secondary) }
            }
            if !s.changes.isEmpty {
                TitledCard("What Changed") {
                    ForEach(s.changes, id: \.self) { Text($0).font(.subheadline) }
                }
            }
            if let follow = s.followUp {
                TitledCard("Last Week's Experiment") {
                    Text(follow).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        Button("Keep Going") { model.log(.planner, "experiment_kept") }
                        Button("Stop") { model.endExperiment() }
                    }
                    .font(.subheadline).buttonStyle(.borderless)
                }
            } else if let current = model.state.experiment {
                TitledCard("Trying This Week") {
                    Text(current.text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    Button("Stop") { model.endExperiment() }.font(.subheadline).buttonStyle(.borderless)
                }
            } else if let suggestion = s.suggestion {
                TitledCard("One Thing to Try", detail: "Optional") {
                    Text(suggestion).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        Button("Try It This Week") { model.startExperiment(s) }
                        Button("Not Now") { model.log(.planner, "experiment_declined", ["kind": s.finding.kind.rawValue]) }
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline).buttonStyle(.borderless)
                    Text("Next week's review says whether it helped.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Time by source: what you told, what was measured, what was assumed, and what's unknown.
struct SourceConfidenceLine: View {
    @Environment(AppModel.self) private var model
    let range: DateInterval

    var body: some View {
        let c = TimeLog.coverage(TimeLog.past(model.state.entries, in: range, now: Date(), book: model.state.dayRules, calendar: model.cal))
        Text("Told \(minutesLabel(c.told)) · Measured \(minutesLabel(c.measured)) · Assumed \(minutesLabel(c.assumed)) · Unknown \(minutesLabel(c.unknown))")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
