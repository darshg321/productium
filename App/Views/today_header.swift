import SwiftUI
import ProductiumCore

// v2.1 §6, §10.2: Today leads with the streak and today's XP. The flame lights the moment one real thing happens
// (gold when no freeze or repair kept the streak); the ring is today's XP against the daily goal.

struct TodayHeader: View {
    @Environment(AppModel.self) private var model
    let now: Date
    @State private var showStreak = false

    var body: some View {
        let lit = model.litToday, streak = model.streak, xp = model.xpToday, goal = model.goalToday
        Button { showStreak = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(lit ? (model.perfectStreak ? Color.yellow : Color.orange) : Color.secondary.opacity(0.4))
                    .symbolEffect(.bounce, value: lit)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(streak) day\(streak == 1 ? "" : "s")").font(.title2.weight(.bold)).contentTransition(.numericText())
                    Text(lit ? (model.state.ledger.freezes > 0 ? "Lit today · \(freezes)" : "Lit today")
                         : streak > 0 ? "\(Streaks.litMinutes) min of work keeps it" : "\(Streaks.litMinutes) min of work starts one")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                XPRing(xp: xp, goal: goal)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.4), value: lit)
        .animation(.spring(duration: 0.4), value: xp)
        .sensoryFeedback(.success, trigger: lit) { old, new in !old && new }
        .accessibilityLabel("Streak \(streak) days, \(lit ? "lit today" : "not lit yet"). \(xp) of \(goal) XP today.")
        .sheet(isPresented: $showStreak) { StreakSheet() }
    }

    private var freezes: String {
        let n = model.state.ledger.freezes
        return "\(n) freeze\(n == 1 ? "" : "s")"
    }
}

/// Today's XP against the daily goal, as a ring with the number inside.
struct XPRing: View {
    let xp: Int
    let goal: Int
    var size: CGFloat = 52

    var body: some View {
        let p = goal > 0 ? min(1, Double(xp) / Double(goal)) : 0
        ZStack {
            Circle().stroke(Color.blue.opacity(0.18), lineWidth: size * 0.12)
            Circle().trim(from: 0, to: max(0.001, p))
                .stroke(xp >= goal ? Color.green : Color.blue, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(xp)").font(.system(size: size * 0.3, weight: .bold, design: .rounded)).contentTransition(.numericText())
                Text("/\(goal)").font(.system(size: size * 0.17)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("\(xp) of \(goal) XP")
    }
}

/// The streak's rules and its settings: the daily goal, the commitment, freezes and days off.
struct StreakSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var dayOff = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()

    var body: some View {
        let ledger = model.state.ledger
        NavigationStack {
            List {
                Section {
                    LabeledContent("Streak", value: "\(model.streak) day\(model.streak == 1 ? "" : "s")" + (model.perfectStreak ? " · perfect" : ""))
                    LabeledContent("Freezes", value: "\(ledger.freezes) of \(Streaks.maxFreezes)")
                } footer: {
                    Text("One real thing lights a day: \(Streaks.litMinutes) minutes of work, a queue item done, or the day confirmed in the evening. A missed day is saved by \(2 * Streaks.litMinutes) minutes of work within two days, else by a freeze (one per \(Streaks.freezeMinutes / 60) hours of work).")
                }
                Section {
                    let sleep = SleepGame.skill(ledger)
                    LabeledContent("Sleep streak", value: "\(model.sleepStreak) night\(model.sleepStreak == 1 ? "" : "s")")
                    LabeledContent("Sleep", value: "Lv \(sleep.level) · \(ledger.sleepLit.count) nights · +\(SleepGame.xp(ledger))")
                    if let bed = model.sleepTarget { LabeledContent("Tonight", value: SleepGame.line(bed, calendar: model.cal)) }
                    Toggle("Show the Group", isOn: Binding(get: { model.state.prefs.shareSleep == true }, set: { model.setShareSleep($0) }))
                } header: { Text("Sleep") } footer: {
                    Text("A night counts when you're in bed within \(SleepGame.onTimeMinutes) minutes of the plan and sleep what you need. Its bonus is kept apart from work XP.")
                }
                Section("Daily Goal") {
                    Picker("Daily Goal", selection: Binding(get: { DailyGoal.xp(model.state.prefs) }, set: { model.setDailyGoal($0) })) {
                        ForEach(DailyGoal.presets, id: \.xp) { p in Text("\(p.name) · \(p.xp) XP").tag(p.xp) }
                        if !DailyGoal.presets.contains(where: { $0.xp == DailyGoal.xp(model.state.prefs) }) {
                            Text(DailyGoal.title(DailyGoal.xp(model.state.prefs))).tag(DailyGoal.xp(model.state.prefs))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    if let goal = ledger.streakGoal {
                        LabeledContent("Committed to", value: "\(goal) days")
                        if model.streak >= goal, let next = Streaks.nextGoal(after: goal) {
                            Button("Commit to \(next) Days") { model.commitToStreak(next) }
                        }
                        Button("Drop the Commitment", role: .destructive) { model.commitToStreak(nil) }
                    } else if let next = Streaks.goals.first(where: { $0 > model.streak }) {
                        Button("Commit to \(next) Days") { model.commitToStreak(next) }
                    }
                } header: { Text("Commitment") }
                Section {
                    DatePicker("Day", selection: $dayOff, in: Date()..., displayedComponents: .date)
                    let key = DayKeys.key(dayOff, model.cal)
                    Button(ledger.daysOff.contains(key) ? "Cancel This Day Off" : "Plan a Day Off") { model.toggleDayOff(dayOff) }
                    ForEach(ledger.daysOff.filter { $0 >= DayKeys.key(Date(), model.cal) }.sorted(), id: \.self) { k in
                        Text(DayKeys.date(k, model.cal)?.formatted(.dateTime.weekday(.wide).month().day()) ?? k)
                    }
                } header: { Text("Days Off") } footer: {
                    Text("A day off planned ahead keeps the streak without counting.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Streak")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
