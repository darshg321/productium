import SwiftUI
import ProductiumCore

struct TasksView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tasks.grouping") private var grouping: TaskGrouping = .due
    @AppStorage("tasks.showDone") private var showDone = false
    @State private var query = ""
    @State private var clearing: WorkItem?
    @State private var adding = false
    @State private var reviewingWhiteboard = false

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { ctx in
                let now = ctx.date
                let sections = TaskBoard.sections(items: model.state.items, grouping: grouping, query: query,
                                                  showDone: showDone, now: now, calendar: model.cal)
                List {
                    if query.isEmpty {
                        Section { TaskSummaryCard(now: now) }
                        if model.state.items.contains(where: { $0.isOpen && $0.due < now }) {
                            Section { PastDueCard(now: now) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                        }
                        Section {
                            NavigationLink { SkillsProgressView().navigationTitle("Goals") } label: {
                                LabeledContent("Goals", value: "Level \(model.overallLevel.level) · \(Levels.hours(model.overallLevel.minutes))")
                            }
                        }
                        if let board = model.whiteboardBoard, board == WhiteboardClient()?.board {
                            let count = model.whiteboardPending.filter { model.state.taskApprovalReceipts[$0.source(on: board).key] == nil }.count
                            if count > 0 {
                                Button("Review Whiteboard Selections (\(count))", systemImage: "list.bullet.rectangle") { reviewingWhiteboard = true }
                            }
                        }
                    }
                    ForEach(sections) { s in
                        Section {
                            ForEach(s.items) { item in TaskRow(item: item, now: now, onClear: { clearing = $0 }) }
                        } header: {
                            sectionHeader(s)
                        }
                    }
                    if sections.isEmpty {
                        Section {
                            if query.isEmpty {
                                ContentUnavailableView {
                                    Label("No Tasks", systemImage: "checklist")
                                } description: {
                                    Text("Add a task here, or use the Box on Today to capture an assignment.")
                                }
                            } else {
                                ContentUnavailableView.search(text: query)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .animation(.default, value: sections.map(\.id))
            }
            .searchable(text: $query, prompt: "Tasks, subjects, topics")
            .navigationTitle("Tasks")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Group By", selection: $grouping) {
                            ForEach(TaskGrouping.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Toggle("Show Done", isOn: $showDone)
                    } label: {
                        Label("View Options", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Add Task", systemImage: "plus") { adding = true }
                }
            }
            .sheet(item: $clearing) { ClearSheet(item: $0) }
            .sheet(isPresented: $adding) { TaskEditor() }
            .sheet(isPresented: $reviewingWhiteboard) { WhiteboardRequests() }
            .task { await model.refreshWhiteboard() }
        }
    }

    @ViewBuilder private func sectionHeader(_ s: TaskSection) -> some View {
        switch s.tone {
        case .alert where s.id == "past":
            Label(s.title, systemImage: "exclamationmark.circle.fill").foregroundStyle(Theme.alert)
        case .done:
            Label(s.title, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        default:
            HStack {
                Text(s.title)
                Spacer()
                Text("\(s.items.count)").monospacedDigit()
            }
        }
    }
}

struct TaskSummaryCard: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        let s = TaskBoard.summary(items: model.state.items, plan: model.state.plan,
                                  factor: { _ in 1 }, now: now, calendar: model.cal, entries: model.state.entries)
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack(alignment: .top, spacing: 10) {
                stat("Open", "\(s.open)", Theme.focus)
                stat("This Week", "\(s.dueThisWeek)", .orange)
                stat("Past Due", "\(s.pastDue)", s.pastDue > 0 ? Theme.alert : .secondary)
            }
            if s.minutesLeft > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    AdaptiveStack(spacing: 2) {
                        Text("\(minutesLabel(s.minutesLeft)) of work left").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(minutesLabel(s.minutesPlanned)) planned").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(s.minutesPlanned), total: Double(max(1, s.minutesLeft)))
                        .tint(s.minutesPlanned >= s.minutesLeft ? Theme.focus : .orange)
                    if s.minutesPlanned < s.minutesLeft {
                        Text("Some of it doesn't fit before it's due. Those tasks have a warning sign.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(color)
            Text(value).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TaskRow: View {
    @Environment(AppModel.self) private var model
    let item: WorkItem
    let now: Date
    var onClear: (WorkItem) -> Void = { _ in }

    var body: some View {
        let facts = model.taskRowFacts(now: now)[item.id]
        let steps = facts?.steps ?? []
        let left = facts?.left ?? 0
        let logged = facts?.logged ?? 0
        let next = TaskBoard.nextAsk(for: item, steps: steps, plan: model.state.plan)
        let short = (model.state.plan.shortfalls[item.id] ?? 0) > 0
        NavigationLink { TaskDetailView(itemId: item.id) } label: {
            HStack(spacing: 12) {
                Button {
                    withAnimation { item.isDone ? model.reopen(item.id) : model.complete(item.id) }
                } label: {
                    Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(item.isDone ? Color.green : Theme.color(for: item, in: model.state))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(item.isDone ? "Mark \(item.title) not done" : "Mark \(item.title) done")

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .strikethrough(item.isDone)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Label(item.kind.title, systemImage: item.kind.symbol).labelStyle(.iconOnly)
                            .foregroundStyle(Theme.color(for: item, in: model.state))
                        Text(subtitle(steps: steps))
                            .foregroundStyle(item.isOpen && item.due < now ? Theme.alert : .secondary)
                    }
                    .font(.caption)
                    if item.isOpen {
                        if let n = next {
                            Label("\(Theme.dayTitle(n.day, calendar: model.cal)) · \(minutesLabel(n.minutes))", systemImage: "list.number")
                                .font(.caption).foregroundStyle(Theme.focus)
                        } else if left > 0 && item.due > now {
                            Label("Not planned yet", systemImage: "calendar.badge.exclamationmark")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
                Spacer(minLength: 0)
                if item.isOpen {
                    VStack(alignment: .trailing, spacing: 4) {
                        if short {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                .accessibilityLabel("Not enough time planned")
                        }
                        if left > 0 {
                            Text(minutesLabel(left)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if steps.isEmpty && logged > 0 {
                            ProgressView(value: min(1, Double(logged) / Double(max(1, logged + left))))
                                .frame(width: 44).tint(Theme.focus)
                        }
                    }
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if item.isDone {
                Button { model.reopen(item.id) } label: { Label("Not Done", systemImage: "arrow.uturn.backward") }.tint(.gray)
            } else {
                Button { model.complete(item.id) } label: { Label("Done", systemImage: "checkmark") }.tint(.green)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { model.delete(item.id) } label: { Label("Delete", systemImage: "trash") }
            if item.isOpen {
                Button { onClear(item) } label: { Label("Clear", systemImage: "xmark.circle") }.tint(.orange)
                Button { model.startTask(item) } label: { Label("Start", systemImage: "play.fill") }.tint(Theme.focus)
            }
        }
        .contextMenu {
            if item.isOpen {
                Button { model.startTask(item) } label: { Label("Start", systemImage: "play.fill") }
                Button { model.complete(item.id) } label: { Label("Done", systemImage: "checkmark.circle") }
                Button { onClear(item) } label: { Label("Clear (not doing it)", systemImage: "xmark.circle") }
            }
            Button(role: .destructive) { model.delete(item.id) } label: { Label("Delete (made by mistake)", systemImage: "trash") }
        }
    }

    /// "Due tomorrow", "Due Fri Dec 18, 8:30 AM": the time only when it isn't the end of the day, the date only past tomorrow.
    private var dueLabel: String {
        let cal = Calendar.current
        let endOfDay = cal.component(.hour, from: item.due) == 23 && cal.component(.minute, from: item.due) == 59
        let day = Theme.nearDay(item.due, calendar: cal)?.lowercased() ?? item.due.dayAndDate
        return endOfDay ? "Due \(day)" : "Due \(day), \(item.due.hm)"
    }

    private func subtitle(steps: [WorkItem]) -> String {
        var parts: [String] = []
        if item.isDone, let d = item.doneAt { parts.append("Done \(d.relativeDay)") }
        else { parts.append(dueLabel) }
        if let s = item.subject, !s.isEmpty { parts.append(s.capitalized) }
        if !steps.isEmpty { parts.append("\(steps.filter(\.isDone).count)/\(steps.count) steps") }
        if item.isOpen, let p = item.putOffLabel { parts.append(p) }
        return parts.joined(separator: " · ")
    }
}

struct PastDueCard: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        let queue = model.state.items.filter { $0.isOpen && $0.due < now }.sorted { $0.due < $1.due }
        if let t = queue.first {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("Past Due")
                PeekStack(remaining: queue.count, next: queue.dropFirst().first?.title,
                          onLeft: { model.clear(t.id, why: "past due") }, onRight: { model.moveToTomorrow(t.id) }) {
                    HStack(alignment: .top) {
                        IconTile(symbol: "exclamationmark.circle.fill", color: Theme.alert)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.title).font(.body).lineLimit(2)
                            Text("Was due \(t.due.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button("Tomorrow") { model.moveToTomorrow(t.id) }.buttonStyle(.borderedProminent)
                        Button("Done") { model.complete(t.id) }.buttonStyle(.bordered)
                        Button("Drop", role: .destructive) { model.clear(t.id, why: "past due") }.buttonStyle(.bordered)
                    }
                    .font(.subheadline)
                    .id(t.id)
                }
            }
        }
    }
}
