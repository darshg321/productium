import SwiftUI
import ProductiumCore

// v2.0 §5.6: Goals are the one concept. Each goal that is time to put in is a skill: it levels on its own hours,
// and every level shows the hours it is made of. Limits (time to stay under) are listed apart; they earn nothing.

struct SkillsProgressView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            GoalsEditor().padding(16)
        }
        .background(Theme.background)
    }
}

struct GoalsEditor: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false

    var body: some View {
        let overall = model.overallLevel
        let recent = model.recentWork
        let skills = model.skills
        let limits = model.state.goals.filter { $0.active && $0.direction == .atMost }
        VStack(alignment: .leading, spacing: 22) {
            TitledCard("Overall", detail: "Level \(overall.level)") {
                HStack(alignment: .firstTextBaseline) {
                    Text(Levels.hours(overall.minutes)).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                    Text("worked").foregroundStyle(.secondary)
                    Spacer()
                }
                ProgressView(value: overall.fraction).tint(.blue)
                Text("\(Levels.hours(overall.toNext)) to Level \(overall.level + 1) · today \(Levels.hours(recent.today)) · this week \(Levels.hours(recent.week))")
                    .font(.subheadline).foregroundStyle(.secondary)
                if overall.bonus > 0 { Text("+\(overall.bonus) bonus XP, kept apart from hours").font(.caption).foregroundStyle(.secondary) }
                Label(model.streak == 0 ? "\(Streaks.litMinutes) minutes of work starts a streak" : "\(model.streak) day\(model.streak == 1 ? "" : "s") in a row"
                      + (model.state.ledger.freezes > 0 ? " · \(model.state.ledger.freezes) freeze\(model.state.ledger.freezes == 1 ? "" : "s") banked" : ""),
                      systemImage: "flame").font(.subheadline)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("Goals", action: "Add") { adding = true }
                Card {
                    if skills.isEmpty {
                        Text("A goal is something to put hours into: a course, a project, painting. Each one levels on its own hours, and the queue takes them in turn by their weekly targets.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Add a Goal", systemImage: "flag") { adding = true }.buttonStyle(.bordered)
                    }
                    ForEach(Array(skills.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Divider() }
                        skillRow(s)
                    }
                }
            }
            if !limits.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Limits")
                    Card {
                        ForEach(limits) { g in
                            let p = model.progress(g)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(p.line)
                                ProgressView(value: p.fraction).tint(p.met ? .green : .orange)
                            }
                            .swipeActions { Button("Remove", role: .destructive) { model.removeGoal(g.id) } }
                        }
                    }
                }
            }
            Text("1 XP is one minute of tracked work. Unproductive time earns nothing.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
        .sheet(isPresented: $adding) { GoalForm() }
    }

    @ViewBuilder private func skillRow(_ s: SkillLevel) -> some View {
        let goal = model.state.goals.first { $0.id.uuidString == s.id }
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(s.name).font(.headline)
                Spacer()
                Text("Level \(s.level)").font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            ProgressView(value: s.fraction).tint(.blue)
            Text("\(Levels.hours(s.minutes)) · \(Levels.hours(s.toNext)) to Level \(s.level + 1)" + (s.nextMilestone.map { " · next milestone \($0) h" } ?? ""))
                .font(.subheadline).foregroundStyle(.secondary)
            if let goal, goal.target > 0 {
                let p = model.progress(goal)
                Text("This \(goal.period.rawValue): \(minutesLabel(p.value, .long)) of \(minutesLabel(goal.target, .long))")
                    .font(.caption).foregroundStyle(p.met ? Color.green : Color.secondary)
            }
        }
        .contextMenu {
            if let goal { Button("Remove Goal", systemImage: "trash", role: .destructive) { model.removeGoal(goal.id) } }
        }
    }
}

/// A new goal: what it is, where its time is filed, and how much a week (or the most a day, for a limit).
struct GoalForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var category: CategoryID = CategoryTree.studying
    @State private var isLimit = false
    @State private var hours = 3.0
    @State private var minutes = 60

    var body: some View {
        let tree = model.state.categories
        NavigationStack {
            Form {
                Section {
                    TextField("Name (Math, Painting, asic…)", text: $title)
                    Picker("Counts Time In", selection: $category) {
                        ForEach(tree.ordered()) { node in Text(tree.pathText(node.id)).tag(node.id) }
                    }
                } footer: {
                    Text("A course counts its class and its study time together. Tasks and activities can also be given a goal.")
                }
                Section {
                    Toggle("This Is a Limit", isOn: $isLimit)
                    if isLimit {
                        Stepper(value: $minutes, in: 15...600, step: 15) { LabeledContent("At Most a Day", value: minutesLabel(minutes, .long)) }
                    } else {
                        Stepper(value: $hours, in: 0.5...40, step: 0.5) { LabeledContent("Weekly Target", value: Levels.hours(Int(hours * 60))) }
                    }
                } footer: {
                    Text(isLimit ? "A limit earns no XP." : "The weekly target is what the queue balances goals by.")
                }
            }
            .navigationTitle("New Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        model.addGoal(Goal(title: name.isEmpty ? tree.node(category)?.name ?? "Goal" : name, measure: .category(category),
                                           period: isLimit ? .day : .week, target: isLimit ? minutes : Int(hours * 60),
                                           direction: isLimit ? .atMost : .atLeast, createdAt: Date()))
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
