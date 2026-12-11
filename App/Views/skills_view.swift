import SwiftUI
import ProductiumCore

struct SkillsProgressView: View {
    @Environment(AppModel.self) private var model
    @State private var editingGoals = false

    /// v1.8 §7: one progress loop: finished tasks and steps add up to permanent milestones. Any order counts the
    /// same; minutes logged, streaks and levels don't.
    var body: some View {
        let p = model.stepProgress
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                TitledCard("Milestones") {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(p.total)").font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                        Text("finished").foregroundStyle(.secondary)
                        Spacer()
                        Text("Next at \(p.milestone)").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ProgressView(value: p.fraction).tint(.blue)
                    Text("\(p.thisWeek) this week · \(p.lastWeek) last week").font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Goals", action: "Edit") { editingGoals = true }
                    Card {
                        if p.goals.isEmpty {
                            Text("Link tasks to a goal and its finished steps show here.").font(.subheadline).foregroundStyle(.secondary)
                            Button("Add a Goal", systemImage: "flag") { editingGoals = true }.buttonStyle(.bordered)
                        }
                        ForEach(p.goals) { g in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.title).font(.headline)
                                Text("\(g.doneThisWeek) done this week · \(g.open) open").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Text("Finishing a task or one of its steps counts, in any order. Time logged, streaks and levels don't.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .sheet(isPresented: $editingGoals) {
            NavigationStack {
                ScrollView { GoalsEditor().padding(16) }
                    .background(Theme.background)
                    .navigationTitle("Goals")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editingGoals = false } } }
            }
        }
    }
}
