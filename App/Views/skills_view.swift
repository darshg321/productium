import SwiftUI
import ProductiumCore

struct SkillsView: View {
    var body: some View {
        NavigationStack {
            SkillsProgressView()
                .navigationTitle("Skills")
        }
    }
}

struct SkillsProgressView: View {
    @Environment(AppModel.self) private var model
    @State private var streak: TrackingStreak?
    let compact: Bool

    init(compact: Bool = false) { self.compact = compact }

    var body: some View {
        Group {
            if compact {
                if let streak {
                    Card {
                        level(streak)
                        Button("View Skills", systemImage: "chart.bar.xaxis") {
                            model.deepLink = "productium://skills"
                        }
                        .font(.subheadline).buttonStyle(.borderless)
                    }
                }
            } else {
                List {
                    if let streak {
                        Section {
                            ForEach(WorkSkill.allCases, id: \.self) { skill in
                                skillRow(skill, minutes: streak.skillMinutes[skill, default: 0])
                            }
                        } header: {
                            Text("Skill Levels")
                        } footer: {
                            Text("Earn 1 XP per 6 minutes of tracked work in a skill.")
                        }
                        Section {
                            level(streak)
                        } header: {
                            Text("Overall Progress")
                        } footer: {
                            Text("Earn 1 XP per 6 minutes of active work, 20 XP for a tracked day, and 40 XP for a completed life goal or milestone.")
                        }
                        if !streak.recent.isEmpty {
                            streakSection(streak)
                        }
                    } else {
                        ProgressView("Loading Skills…")
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .task(id: model.state.entries) {
            let snapshot = model.state, cal = model.cal, now = Date()
            let task = Task.detached(priority: .utility) { TrackingStreak.make(snapshot, now: now, calendar: cal) }
            let result = await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
            if !Task.isCancelled { streak = result }
        }
    }

    private func streakSection(_ streak: TrackingStreak) -> some View {
        Section {
            LabeledContent("Current", value: "\(streak.current) days")
            LabeledContent("Longest", value: "\(streak.longest) days")
            LabeledContent("This Month", value: "\(streak.daysThisMonth) days")
            LabeledContent("Freezes", value: "\(streak.freezes) / \(TrackingStreak.maxFreezes)")
            if streak.freezes < TrackingStreak.maxFreezes {
                Text("\(minutesLabel(TrackingStreak.minutesPerFreeze - streak.minutesTowardFreeze)) of active work until the next freeze.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Recent Days") {
                ForEach(streak.recent.reversed()) { day in
                    LabeledContent(day.id, value: "\(day.untracked) min untracked · \(day.status)")
                        .font(.caption)
                }
            }
        } header: {
            Text("Tracking Streak")
        } footer: {
            Text("A day counts at 80% of waking time tracked.")
        }
    }

    private func skillRow(_ skill: WorkSkill, minutes: Int) -> some View {
        let progress = ProductiumLevel(xp: minutes / 6)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(skill.rawValue).font(.subheadline.weight(.semibold))
                Spacer()
                Text("Level \(progress.level)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(progress.earned), total: Double(progress.required))
            Text("\(minutesLabel(minutes)) tracked · \(progress.required - progress.earned) XP to next level")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func level(_ streak: TrackingStreak) -> some View {
        let completed = model.state.lifeGoals.filter { $0.completedAt != nil }.count
        let xp = streak.activeWorkMinutes / 6 + streak.qualifyingDays * 20 + completed * 40
        let progress = ProductiumLevel(xp: xp)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Level \(progress.level)", systemImage: "chart.line.uptrend.xyaxis")
                Spacer()
                Label(streak.current == 1 ? "1-day streak" : "\(streak.current)-day streak", systemImage: "flame")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.semibold))
            ProgressView(value: Double(progress.earned), total: Double(progress.required))
            Text("\(progress.required - progress.earned) XP to Level \(progress.level + 1)")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
