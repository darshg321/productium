import SwiftUI
import ProductiumCore

/// One recommended next action with its reason and how to do it, two alternates on request, the rest of today's
/// fixed points in one line, the group's pick for you, and the day's last material plan change in one line.
/// Windows are suggestions: any order gets the same credit.
struct NextCard: View {
    @Environment(AppModel.self) private var model
    let now: Date
    @State private var showAlternates = false
    @State private var showChanges = false
    @State private var showing: WorkItem?

    var body: some View {
        let actions = model.nextActions
        let progress = model.stepProgress
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Next")
            Card {
                if let first = actions.first {
                    row(first, primary: true)
                    if actions.count > 1 {
                        if showAlternates {
                            ForEach(actions.dropFirst()) { a in
                                Divider()
                                row(a, primary: false)
                            }
                        } else {
                            Button("Something Else (\(actions.count - 1))") { withAnimation { showAlternates = true } }
                                .font(.subheadline).buttonStyle(.borderless)
                        }
                    }
                } else {
                    Text(model.running == nil ? "Nothing else planned today. The rest of the day is yours." : "Nothing else planned today.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let anchors = model.dayAnchors(now: now) {
                    Label(anchors, systemImage: "clock")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        .accessibilityLabel("Later today: \(anchors)")
                }
                ForEach(Array(model.groupPicks), id: \.key) { group, pick in
                    if !pick.done {
                        Divider()
                        pickRow(pick, group: group)
                    }
                }
                Divider()
                HStack {
                    Label("\(progress.thisWeek) done this week · \(progress.toNext) to \(progress.milestone)", systemImage: "flag.checkered")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    if let changes = model.planChanges, model.cal.isDate(changes.at, inSameDayAs: now) {
                        Button("Plan updated \(changes.at.hm)") { showChanges = true }
                            .font(.footnote).buttonStyle(.borderless)
                    }
                }
            }
        }
        .sheet(item: $showing) { i in NavigationStack { TaskDetailView(itemId: i.id) } }
        .sheet(isPresented: $showChanges) { PlanChangesSheet() }
    }

    @ViewBuilder private func row(_ a: NextAction, primary: Bool) -> some View {
        let item = model.state.items.first { $0.id == a.itemId }
        let color = item.map { Theme.color(for: $0, in: model.state) } ?? Theme.focus
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                IconTile(symbol: item?.kind.symbol ?? "pencil.line", color: color, size: primary ? 38 : 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.title).font(primary ? .headline : .body).lineLimit(2)
                    Text(a.line).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if primary, let how = a.how {
                        Text(how).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { showing = item }
                Spacer(minLength: 4)
                if !primary, let item {
                    Button { model.startTask(item) } label: { Image(systemName: "play.fill") }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.circle).tint(color)
                        .accessibilityLabel("Start \(item.title)")
                }
            }
            if primary, let item {
                HStack(spacing: 8) {
                    Button(a.kind == .resume ? "Continue" : "Start") { model.startTask(item) }
                        .buttonStyle(.borderedProminent).tint(color)
                    Button("Not Now") { withAnimation { model.notNow(item.id) } }.buttonStyle(.bordered)
                    Button("Done") { withAnimation { model.complete(item.id) } }.buttonStyle(.bordered)
                    Spacer(minLength: 0)
                    Menu {
                        if let b = a.blockId { Button("Not Today", systemImage: "arrow.uturn.forward") { model.notToday(blockId: b) } }
                        Button("Open Task", systemImage: "info.circle") { showing = item }
                    } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                        .accessibilityLabel("More")
                }
                .font(.subheadline.weight(.medium))
            }
        }
    }

    @ViewBuilder private func pickRow(_ pick: GroupPick, group: String) -> some View {
        let item = model.groupPickItem(pick)
        let name = model.state.leaderboard.groups.first { $0.id == group }?.name ?? "your group"
        VStack(alignment: .leading, spacing: 6) {
            Label("Group pick: \(pick.title)", systemImage: "flag.fill").font(.subheadline.weight(.semibold))
            Text("Picked by \(pick.byName) · counts toward \(name)'s quest").font(.caption).foregroundStyle(.secondary)
            if let item {
                Text(fit(item)).font(.caption).foregroundStyle(fits(item) ? Color.secondary : Color.orange)
                HStack(spacing: 8) {
                    Button("Start") { model.startTask(item) }.buttonStyle(.bordered)
                    Button("Done") { model.complete(item.id) }.buttonStyle(.bordered)
                }
                .font(.subheadline)
            } else {
                Button("Add to Tasks for Today") { model.addGroupPick(pick) }.font(.subheadline).buttonStyle(.bordered)
            }
        }
    }

    private func plannedToday(_ item: WorkItem) -> Int {
        model.state.studyMinutesLeftToday(for: [item.id], now: now, calendar: model.cal)
    }

    private func fits(_ item: WorkItem) -> Bool {
        plannedToday(item) >= TaskProgress.remaining(item, entries: model.state.entries, now: now) || !item.isOpen
    }

    private func fit(_ item: WorkItem) -> String {
        let left = TaskProgress.remaining(item, entries: model.state.entries, now: now)
        let planned = plannedToday(item)
        if planned >= left { return "Fits today: \(minutesLabel(planned)) planned." }
        let short = model.state.plan.shortfalls[item.id] ?? 0
        return short > 0 ? "Doesn't fit: \(minutesLabel(short)) short before it's due. Swap something or move a deadline."
            : "\(minutesLabel(planned)) of \(minutesLabel(left)) planned today; the rest is later this week."
    }
}

struct PlanChangesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.planChanges?.lines ?? [], id: \.self) { Text($0).font(.subheadline) }
                } footer: {
                    Text("Only sessions that moved 15 minutes or more today. Time you logged and sessions you pinned don't move.")
                }
            }
            .navigationTitle("Plan Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Today's untracked and assumed stretches in one quiet card. Collapsed by default; leaving things unknown is fine.
struct CatchUpCard: View {
    @Environment(AppModel.self) private var model
    let now: Date
    @State private var open = false

    var body: some View {
        let slices = model.todaySlices(now)
        let gaps = Goals.closedGaps(slices, now: now, calendar: model.cal)
        let assumed = model.state.confirmationQueue(slices, now: now, calendar: model.cal)
        let count = gaps.count + assumed.count
        if count > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation { open.toggle() } } label: {
                    Card(padding: 14) {
                        HStack {
                            Label("Catch Up", systemImage: "clock.arrow.circlepath").font(.headline)
                            Spacer()
                            Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
                            Image(systemName: open ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Untracked and assumed stretches today. Leaving them unknown is fine.")
                if open {
                    GapsCard(now: now)
                    AssumedCard(now: now)
                    Button("Leave the Rest Unknown") { withAnimation { open = false } }
                    .font(.subheadline).buttonStyle(.borderless).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
            }
        }
    }
}
