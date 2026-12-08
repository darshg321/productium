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
    @State private var editingGoals = false

    var body: some View {
        ScrollView {
            if let streak = model.progress, let level = model.level {
                let goals = model.state.lifeGoals.filter { $0.parentId == nil }
                VStack(alignment: .leading, spacing: 22) {
                    LevelHero(level: level)
                    StreakCard(streak: streak)
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader("Skills", action: goals.isEmpty ? nil : "Goals") { editingGoals = true }
                        if goals.isEmpty {
                            Card {
                                Text("Each goal you set is a skill. Time on its tasks, milestones and targets levels it up.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Button("Add a Goal", systemImage: "flag") { editingGoals = true }
                                    .buttonStyle(.bordered)
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                                ForEach(Array(goals.enumerated()), id: \.element.id) { i, goal in
                                    SkillTile(goal: goal, minutes: streak.goalMinutes[goal.id, default: 0],
                                              level: streak.skillLevel(goal, in: model.state.lifeGoals),
                                              color: SkillTile.palette[i % SkillTile.palette.count])
                                }
                            }
                        }
                    }
                    TitledCard("Earning XP") {
                        earn("1 XP", "for every 6 minutes of tracked work or time toward a goal", "timer")
                        earn("\(TrackingStreak.xpPerTrackedDay) XP", "for a day with 80% of waking time tracked", "checkmark.circle")
                        earn("\(TrackingStreak.xpPerTarget) XP", "for each day or week a target is met", "target")
                        earn("\(TrackingStreak.xpPerGoal) XP", "for a goal or milestone you complete", "flag")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            }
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

    private func earn(_ xp: String, _ text: String, _ symbol: String) -> some View {
        Label {
            Text("**\(xp)** \(text)").font(.subheadline)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.purple)
        }
    }
}

/// The level, large, inside its progress ring.
private struct LevelHero: View {
    let level: ProductiumLevel
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let fraction = Double(level.earned) / Double(max(1, level.required))
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(Color.purple.opacity(0.18), lineWidth: 18)
                Circle().trim(from: 0, to: max(0.001, shown))
                    .stroke(Color.purple, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("Level").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Text("\(level.level)")
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .contentTransition(.numericText(value: Double(level.level)))
                }
            }
            .frame(width: 190, height: 190)
            .padding(.top, 8)
            Text("\(level.earned) of \(level.required) XP").font(.headline).monospacedDigit()
            Text("\(level.required - level.earned) XP to Level \(level.level + 1)").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .onAppear {
            if reduceMotion { shown = fraction } else { withAnimation(.spring(duration: 1.1)) { shown = fraction } }
        }
        .onChange(of: fraction) { _, f in withAnimation(.spring(duration: 0.6)) { shown = f } }
        .animation(.spring, value: level.level)
    }
}

private struct StreakCard: View {
    let streak: TrackingStreak

    var body: some View {
        TitledCard("Streak", detail: "Longest \(streak.longest) days") {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(streak.current > 0 ? Color.orange : Color.secondary)
                    .symbolEffect(.bounce, value: streak.current)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(streak.current == 1 ? "1 day" : "\(streak.current) days")
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .contentTransition(.numericText(value: Double(streak.current)))
                    Text("\(streak.daysThisMonth) this month").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 3) {
                        ForEach(0..<TrackingStreak.maxFreezes, id: \.self) { i in
                            Image(systemName: i < streak.freezes ? "snowflake.circle.fill" : "snowflake.circle")
                                .foregroundStyle(i < streak.freezes ? Color.cyan : Color.secondary)
                        }
                    }
                    .font(.title2)
                    Text("Freezes").font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(streak.freezes) of \(TrackingStreak.maxFreezes) freezes")
            }
            .accessibilityElement(children: .combine)
            StreakCalendar(streak: streak)
            Text(streak.freezes < TrackingStreak.maxFreezes
                 ? "A day counts at 80% of waking time tracked. \(minutesLabel(TrackingStreak.minutesPerFreeze - streak.minutesTowardFreeze)) more work earns a freeze."
                 : "A day counts at 80% of waking time tracked. A freeze covers a day that doesn't.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// The last four weeks: a filled dot for a day that counted, a snowflake for a freeze, an outline for today.
private struct StreakCalendar: View {
    let streak: TrackingStreak

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let first = cal.date(byAdding: .day, value: -21, to: weekStart) ?? weekStart
        let days = (0..<28).compactMap { cal.date(byAdding: .day, value: $0, to: first) }
        let byKey = Dictionary(streak.recent.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(0..<7, id: \.self) { i in
                Text(symbols[(cal.firstWeekday - 1 + i) % 7]).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            ForEach(days, id: \.self) { d in
                dot(d > today ? nil : byKey[DayKeys.key(d, cal)], isToday: d == today, future: d > today)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(streak.recent.suffix(28).filter(\.qualifies).count) of the last 28 days counted")
    }

    @ViewBuilder private func dot(_ day: TrackingStreak.Day?, isToday: Bool, future: Bool) -> some View {
        ZStack {
            if isToday {
                Circle().strokeBorder(Color.orange, lineWidth: 2)
            } else if let day, day.qualifies {
                Circle().fill(Color.orange)
            } else if let day, day.usedFreeze {
                Circle().fill(Color.cyan.opacity(0.2))
                Image(systemName: "snowflake").font(.caption2.weight(.bold)).foregroundStyle(.cyan)
            } else {
                Circle().fill(Color(.tertiarySystemFill)).opacity(future ? 0.4 : 1)
            }
        }
        .frame(width: 26, height: 26)
    }
}

private struct SkillTile: View {
    static let palette: [Color] = [.blue, .orange, .green, .teal, .pink, .indigo]
    let goal: LifeGoal
    let minutes: Int
    let level: ProductiumLevel
    let color: Color

    var body: some View {
        let fraction = Double(level.earned) / Double(max(1, level.required))
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ZStack {
                    Circle().stroke(color.opacity(0.2), lineWidth: 5)
                    Circle().trim(from: 0, to: max(0.001, fraction))
                        .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: goal.completedAt == nil ? "flag.fill" : "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(color)
                }
                .frame(width: 42, height: 42)
                Spacer()
                Text("\(level.level)")
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.title).font(.headline).lineLimit(2)
                Text(minutes == 0 ? "Not started" : minutesLabel(minutes)).font(.subheadline).foregroundStyle(.secondary)
                Text("\(level.required - level.earned) XP to Level \(level.level + 1)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(goal.title), level \(level.level), \(minutesLabel(minutes)) tracked")
    }
}

/// Level and streak on Today: tap for Skills.
struct ProgressSummaryCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let streak = model.progress, let level = model.level {
            Button { model.deepLink = "productium://skills" } label: {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Color.purple.opacity(0.18), lineWidth: 5)
                        Circle().trim(from: 0, to: max(0.001, Double(level.earned) / Double(max(1, level.required))))
                            .stroke(Color.purple, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(level.level)").font(.system(.headline, design: .rounded).weight(.bold))
                    }
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Level \(level.level)").font(.headline).foregroundStyle(.primary)
                        Text("\(level.required - level.earned) XP to Level \(level.level + 1)").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    StreakLabel(days: streak.current).font(.title3.weight(.semibold))
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Skills")
        }
    }
}

struct StreakLabel: View {
    let days: Int

    var body: some View {
        Label {
            Text("\(days)").monospacedDigit().foregroundStyle(.primary).contentTransition(.numericText(value: Double(days)))
        } icon: {
            Image(systemName: "flame.fill").foregroundStyle(days > 0 ? Color.orange : Color.secondary)
        }
        .labelStyle(.titleAndIcon)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(days == 1 ? "1-day streak" : "\(days)-day streak")
    }
}

/// The streak in a tab's toolbar: tap for Skills.
struct StreakToolbar: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if let streak = model.progress {
                    Button { model.deepLink = "productium://skills" } label: {
                        HStack(spacing: 8) {
                            StreakLabel(days: streak.current)
                            if let level = model.level { Text("Lv \(level.level)").monospacedDigit().foregroundStyle(.purple) }
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel("Streak \(streak.current) days, level \(model.level?.level ?? 1)")
                }
            }
        }
    }
}

extension View {
    func streakToolbar() -> some View { modifier(StreakToolbar()) }
}
