import SwiftUI
import ProductiumCore

// v2.1 §6.3–6.4, §11.3–11.4: today's quests, the season, terms, commitments, the friend quest and studying now.

struct QuestsCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let quests = model.quests
        if !quests.isEmpty {
            Card(padding: 14) {
                CardHeader(title: "Quests", symbol: "scroll", color: .purple, detail: "\(quests.filter(\.done).count) of \(quests.count)")
                ForEach(quests, id: \.quest.id) { q in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: q.done ? "checkmark.circle.fill" : "circle").foregroundStyle(q.done ? .green : .secondary)
                        AdaptiveStack(spacing: 4) {
                            Text(q.quest.title).font(.subheadline).strikethrough(q.done, color: .secondary)
                            Spacer(minLength: 4)
                            if let p = q.progress, !q.done { Text(p).font(.caption).foregroundStyle(.secondary) }
                            else { Text("+\(10)").font(.caption.weight(.semibold)).foregroundStyle(q.done ? .green : .secondary) }
                        }
                    }
                }
            }
        }
    }
}

struct SeasonCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let s = model.season {
            TitledCard("Season: \(s.term.name)", detail: "Week \(s.week) of \(s.weeks)") {
                HStack {
                    Text("Season Lv \(s.level.level)").font(.headline)
                    Spacer()
                    Text("\(s.xp) XP" + (s.lastXP.map { " · last term \($0)" } ?? "")).font(.subheadline).foregroundStyle(.secondary)
                }
                ProgressView(value: s.level.fraction).tint(.purple)
                ForEach(s.hours.prefix(4), id: \.name) { h in LabeledContent(h.name, value: Levels.hours(h.minutes)).font(.subheadline) }
                if let best = s.bestWeek {
                    LabeledContent("Best week", value: "\(best.start.formatted(.dateTime.month().day())) · \(Levels.hours(best.minutes))").font(.subheadline)
                }
                LabeledContent("Longest streak", value: "\(s.longestStreak) days").font(.subheadline)
                LabeledContent("Nights on target", value: "\(s.sleepNights)").font(.subheadline)
                if !s.badges.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(s.badges) { b in Label(b.title, systemImage: b.symbol).font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6).background(.purple.opacity(0.15), in: Capsule()) } }
                    }
                }
                if Seasons.isExamSeason(s.term, now: Date()) {
                    Text("Exam season: review sessions on time count as quests.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Terms (§11.4): each is a season. Typed here, or read from a school calendar sent to the Inbox (§13 Q4).
struct TermsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var start = Date()
    @State private var end = Calendar.current.date(byAdding: .month, value: 4, to: Date()) ?? Date()

    var body: some View {
        let terms = (model.state.prefs.terms ?? []).sorted { $0.start < $1.start }
        List {
            Section {
                ForEach(terms) { t in
                    LabeledContent(t.name, value: "\(t.start.formatted(date: .abbreviated, time: .omitted)) – \(t.end.formatted(date: .abbreviated, time: .omitted))")
                        .swipeActions { Button("Delete", role: .destructive) { model.setTerms(terms.filter { $0.id != t.id }) } }
                }
            } footer: {
                Text("Each term is a season: season XP and badges start again, lifetime levels never do. "
                     + "Or send your school calendar to the Inbox as a PDF, screenshot or text.")
            }
            Section("Add a Term") {
                TextField("Name (e.g. Semester 2)", text: $name)
                DatePicker("Starts", selection: $start, displayedComponents: .date)
                DatePicker("Ends", selection: $end, in: start..., displayedComponents: .date)
                Button("Add") {
                    model.setTerms(terms + [Term(name: name.trimmingCharacters(in: .whitespaces), start: Calendar.current.startOfDay(for: start),
                                                 end: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end)) ?? end)])
                    name = ""
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .navigationTitle("Terms")
    }
}

struct CommitmentSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var minutes = 120
    @State private var goal: UUID?
    @State private var due = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()

    var body: some View {
        let skills = Levels.skillGoals(model.state.goals)
        NavigationStack {
            Form {
                Stepper(value: $minutes, in: 30...1200, step: 30) { LabeledContent("Time", value: Levels.hours(minutes)) }
                Picker("On", selection: $goal) {
                    Text("Any work").tag(UUID?.none)
                    ForEach(skills) { Text($0.title).tag(Optional($0.id)) }
                }
                DatePicker("By", selection: $due, in: Date()..., displayedComponents: .date)
                Section { Text(text(skills)).foregroundStyle(.secondary) } footer: { Text("The group sees it, and whether you kept it.") }
            }
            .navigationTitle("Commit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Commit") { model.addCommitment(text(skills), minutes: minutes, goalId: goal, due: due); dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func text(_ skills: [Goal]) -> String {
        let on = goal.flatMap { g in skills.first { $0.id == g }?.title }.map { " of \($0)" } ?? ""
        return "I'll do \(Levels.hours(minutes))\(on) by \(due.formatted(.dateTime.weekday(.wide)))"
    }
}

/// The group's game on its screen: who's studying now (Join), this week's friend quest, and your commitments.
struct GroupGameCard: View {
    @Environment(AppModel.self) private var model
    let group: BoardGroup
    let board: GroupActivityBoard?
    @State private var committing = false

    var body: some View {
        let working = (board?.members ?? []).filter { $0.id != group.memberId && $0.activity?.progress.working == true && $0.activity?.current != nil }
        TitledCard("Together", detail: "This week") {
            if !working.isEmpty {
                ForEach(working) { m in
                    HStack {
                        Label("\(m.name) · \(m.activity?.current?.title ?? "")", systemImage: "person.wave.2").font(.subheadline).lineLimit(1)
                        Spacer()
                        Button("Join") { model.join(m) }.buttonStyle(.bordered)
                    }
                }
            }
            if let q = model.friendQuests[group.id] {
                Text("Friend quest with \(q.names)").font(.subheadline.weight(.semibold))
                ProgressView(value: Double(min(q.target, q.mine + q.theirs)), total: Double(q.target)).tint(q.done ? .green : .blue)
                Text(q.line).font(.caption).foregroundStyle(.secondary)
                if !q.done {
                    ForEach(q.friends, id: \.id) { friend in
                        Menu("Nudge \(friend.name)") {
                            ForEach(FriendQuests.nudges, id: \.self) { line in
                                Button(line) { Task { _ = await model.sendNudge(line, to: friend.id, in: group.id) } }
                            }
                        }
                        .font(.subheadline)
                    }
                }
            }
            ForEach(model.state.commitments.filter { $0.due > Date().addingTimeInterval(-3 * 86400) }) { c in
                LabeledContent(c.text, value: c.kept.map { $0 ? "Kept" : "Missed" } ?? "\(Levels.hours(c.progress(model.state.ledger, calendar: model.cal))) so far")
                    .font(.subheadline)
            }
            Button("Make a Commitment") { committing = true }.font(.subheadline)
        }
        .sheet(isPresented: $committing) { CommitmentSheet() }
    }
}

/// v2.1 §6.2: this week as an image for the group chat or a story: hours, the streak and the top skill.
struct ShareWeekButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let image = rendered() {
            ShareLink(item: image, preview: SharePreview("My week in Productium", image: image)) {
                Label("Share This Week", systemImage: "square.and.arrow.up")
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    @MainActor private func rendered() -> Image? {
        let week = model.recentWork.week
        guard week > 0 else { return nil }
        let card = WeekCard(hours: Levels.hours(week), streak: model.streak, perfect: model.perfectStreak,
                            skill: model.skills.first.map { "\($0.name) · Lv \($0.level)" }, sleep: model.sleepStreak)
        let r = ImageRenderer(content: card)
        r.scale = 3
        return r.uiImage.map { Image(uiImage: $0) }
    }
}

private struct WeekCard: View {
    let hours: String
    let streak: Int
    let perfect: Bool
    let skill: String?
    let sleep: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This week").font(.headline).foregroundStyle(.white.opacity(0.8))
            Text(hours).font(.system(size: 48, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Label("\(streak)-day streak", systemImage: "flame.fill").foregroundStyle(perfect ? .yellow : .orange)
            if let skill { Label(skill, systemImage: "graduationcap.fill").foregroundStyle(.white) }
            if sleep > 0 { Label("\(sleep) nights on target", systemImage: "moon.stars.fill").foregroundStyle(.white) }
            Text("Productium").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
        }
        .font(.title3.weight(.semibold))
        .padding(24)
        .frame(width: 360, alignment: .leading)
        .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
