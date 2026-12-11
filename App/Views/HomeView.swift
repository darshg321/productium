import SwiftUI
import Charts
import UniformTypeIdentifiers
import ProductiumCore

// v1.3 C1: Home is "now", top to bottom: what's running, the box, anything waiting on you, Start / Switch To, mood,
// "What were you doing?", assumed time to confirm, today's rings, then Up Next. How the day and week went is Review.

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Binding var showGroup: Bool
    @State private var now = Date()
    @State private var showingWhiteboard = false
    /// The cards below the box recompute the day's log; they refresh every 30 s, but not while you type.
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .textCase(.uppercase)
                                Spacer(minLength: 8)
                                if let w = model.aiWorking {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.mini)
                                        Text(w).lineLimit(1)
                                    }
                                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    .transition(.opacity)
                                }
                            }
                            .padding(.horizontal, 4)
                            .animation(.default, value: model.aiWorking)
                            if let r = model.running { RunningCard(entry: r) } else if let p = model.state.paused { PausedCard(paused: p, now: now) }
                            DumpBox()
                            AlertCard(now: now)
                            ForEach(model.approvals.filter { $0.turnId == nil }) { a in Card { ApprovalRow(approval: a) } }
                            ForEach(model.state.inference.pending) { QuestionCard(question: $0) }
                        }
                        FocusCard(now: now)
                        NextCard(now: now).id("upnext")
                        StartList(now: now).id("grid")
                        MoodButtons(now: now)
                        CatchUpCard(now: now).id("gaps")
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.scrollTarget) { _, t in if let t { proxy.scrollTo(t, anchor: .top) } }
            }
            .background(Theme.background)
            .refreshable {
                await model.pullToRefresh()
                now = Date()
                Task { await model.refreshRemote() }
            }
            .onReceive(tick) { t in if !model.boxFocused { now = t } }
            .onChange(of: model.state.entries.count) { _, _ in now = Date() }
            .navigationTitle("Today")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Whiteboard", systemImage: "rectangle.dashed") { showingWhiteboard = true }
                    Button("Group", systemImage: "person.2") { showGroup = true }
                }
            }
            .fullScreenCover(isPresented: $showingWhiteboard) { WhiteboardView() }
            .sheet(isPresented: Bindable(model).showShortcutsGuide) { ShortcutsGuideView(inSheet: true) }
            .fileImporter(isPresented: Bindable(model).pickBackupFolder, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { model.chooseBackupFolder(url) }
            }
        }
    }
}

// MARK: - v1.6 C1: a paused session (in the running row's place)

struct PausedCard: View {
    @Environment(AppModel.self) private var model
    let paused: PausedSession
    let now: Date

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.fill")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).background(Color.orange, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(paused.title).font(.headline).lineLimit(1)
                Text("Paused \(minutesLabel(max(0, Int(now.timeIntervalSince(paused.pausedAt) / 60))))")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            RoundControl("Resume", "play.fill", .orange) { model.resumePaused(source: "home") }
            RoundControl("Stop", "stop.fill", .red) { model.clearPause() }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

// MARK: - D1 / D6: what's running (design E: one row above the box)

struct RunningCard: View {
    @Environment(AppModel.self) private var model
    let entry: Entry
    @State private var movingStart = false

    var body: some View {
        let tree = model.state.categories
        let color = Theme.color(category: entry.category, tree: tree)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: Theme.symbol(category: entry.category, tree: tree))
                    .font(.title2)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title).font(.headline).lineLimit(2)
                    if let goal = model.goalLine(for: entry) {
                        Text(goal).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(timerInterval: entry.start...Date.distantFuture, countsDown: false)
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Button { movingStart = true } label: {
                        Text("Started \(entry.start.hm)").font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityHint("Changes when this started")
                }
                Spacer(minLength: 0)
                if let t = entry.taskId, model.state.items.contains(where: { $0.id == t && $0.isOpen }) {
                    RoundControl("Done", "checkmark", .green) { model.complete(t) }
                }
                RoundControl("Pause", "pause.fill", .orange) { model.pauseRunning(source: "home") }
                RoundControl("Stop", "stop.fill", .red) { model.stopRunning(source: "home") }
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .sheet(isPresented: $movingStart) {
            StartTimeSheet(title: "\(entry.title) Started", initial: entry.start) { model.moveRunningStart(to: $0) }
        }
    }
}

// MARK: - Design E: Start / Switch To as a list, filtered by group

struct StartList: View {
    @Environment(AppModel.self) private var model
    let now: Date
    @State private var filter = Filter.suggested
    @State private var showMore = false
    @State private var editing: QuickStart?
    @State private var picking: QuickStart?

    enum Filter: String, CaseIterable, Identifiable {
        case suggested = "Suggested", work = "Work", essentials = "Essentials", free = "Free"
        var id: String { rawValue }
    }

    var body: some View {
        let ranked = model.startButtons(now: now)
        let running = model.running.map { CategoryRules.key($0.title) }
        let all = (ranked.row + ranked.more).filter { !$0.keys.contains(running ?? "") }
        let shown = rows(all)
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(model.running == nil ? "Start" : "Switch To", action: "All") { showMore = true }
            if all.isEmpty {
                Card {
                    Text("Say “starting …” in the box once, and it shows up here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                VStack(spacing: 0) {
                    if shown.isEmpty {
                        Text("Nothing here yet").font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    }
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, b in
                        if i > 0 { Divider().padding(.leading, 58) }
                        row(b, usual: filter == .suggested && i == 0)
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            }
        }
        .sheet(isPresented: $showMore) { MoreButtonsSheet(buttons: ranked.row + ranked.more) }
        .sheet(item: $editing) { b in ButtonEditor(button: b) }
        .sheet(item: $picking) { b in
            StartTimeSheet(title: "Start \(b.title)", initial: Date().addingTimeInterval(-15 * 60)) { model.start(b, at: $0) }
        }
    }

    private func rows(_ all: [QuickStart]) -> [QuickStart] {
        let tree = model.state.categories
        switch filter {
        case .suggested: return Array(all.filter { tree.group($0.category) == .productive }.prefix(4))
        case .work: return Array(all.filter { tree.group($0.category) == .productive }.prefix(6))
        case .essentials: return Array(all.filter { tree.group($0.category) == .essential }.prefix(6))
        case .free: return Array(all.filter { [.rest, .unproductive].contains(tree.group($0.category)) }.prefix(6))
        }
    }

    private func row(_ b: QuickStart, usual: Bool) -> some View {
        let tree = model.state.categories
        return Button { model.start(b) } label: {
            HStack(spacing: 14) {
                IconTile(symbol: b.symbol ?? Theme.symbol(category: b.category, tree: tree),
                         color: Theme.color(category: b.category, tree: tree), size: 30)
                Text(b.title).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength: 8)
                if usual { Text("Usual now").font(.subheadline).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Start \(b.title)")
        .contextMenu {
            Section("Started Earlier") {
                ForEach([5, 10, 15, 30], id: \.self) { m in
                    Button("\(m) min ago", systemImage: "clock.arrow.circlepath") { model.start(b, at: Date().addingTimeInterval(-Double(m) * 60)) }
                }
                Button("Pick a Time…", systemImage: "clock") { picking = b }
            }
            Button("Rename or Change Category", systemImage: "pencil") { editing = b }
            Button("Hide", systemImage: "eye.slash", role: .destructive) { model.hideTile(b) }
        }
    }
}

/// A Home Screen icon: the category's colour, its symbol in white, the name under it (onboarding's activity picker).
struct TileLabel: View {
    let title: String
    let symbol: String
    let color: Color
    let on: Bool
    var pinned = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.pulse, options: .repeating, isActive: on)
                .frame(width: 58, height: 58)
                .background(color, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .padding(4)
                .overlay {
                    if on { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(color, lineWidth: 2.5) }
                }
                .overlay(alignment: .topTrailing) {
                    if pinned {
                        Image(systemName: "pin.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(4).background(Circle().fill(Color(.systemGray)))
                    }
                }
            Text(on ? "Running" : title)
                .font(.caption.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? color : .primary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Icons shrink a little under the finger, like the Home Screen.
struct TilePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct MoreButtonsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let buttons: [QuickStart]

    var body: some View {
        let hidden = model.state.quickStarts.buttons.filter(\.removed).sorted { $0.title < $1.title }
        NavigationStack {
            List {
                Section {
                    ForEach(buttons) { b in
                        Button { model.start(b); dismiss() } label: {
                            SettingsLabel(title: b.title, symbol: b.symbol ?? Theme.symbol(category: b.category, tree: model.state.categories),
                                          color: Theme.color(category: b.category, tree: model.state.categories))
                        }
                        .foregroundStyle(.primary)
                        .swipeActions { Button("Hide", role: .destructive) { model.hideTile(b) } }
                    }
                }
                if !hidden.isEmpty {
                    Section("Hidden") {
                        ForEach(hidden) { b in
                            Button { model.state.quickStarts.unhide(b.id); model.save() } label: {
                                Label("Show \(b.title)", systemImage: "eye")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Start")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ButtonEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let button: QuickStart
    @State private var title = ""
    @State private var category: CategoryID = CategoryTree.other

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $title)
                CategoryPicker(selection: $category)
            }
            .navigationTitle("Start Button")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.state.quickStarts.rename(button.id, to: title)
                        model.state.quickStarts.recategorise(button.id, to: category)
                        model.state.categoryRules.correct(title, from: button.category, to: category, at: Date())
                        model.save()
                        dismiss()
                    }
                }
            }
            .onAppear { title = button.title; category = button.category }
        }
    }
}

// MARK: - G.0: mood buttons

struct MoodButtons: View {
    @Environment(AppModel.self) private var model
    let now: Date
    static let faces: [(Int, String)] = [(1, "😞"), (2, "🙁"), (3, "😐"), (4, "🙂"), (5, "😄")]

    var body: some View {
        // Logged in the last 2 hours: nothing to ask (Review shows it).
        if model.todayMood.map({ now.timeIntervalSince($0.at) >= 2 * 3600 }) ?? true {
            Card {
                HStack {
                    Text("How are you feeling?").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 4)
                    ForEach(Self.faces, id: \.0) { m, face in
                        Button(face) { withAnimation { model.logMood(m, energy: nil, note: model.running?.title) } }
                            .font(.title2).buttonStyle(TilePress())
                            .accessibilityLabel("Mood \(m) of 5")
                    }
                }
            }
        }
    }
}

/// v1.8: no after-block focus survey; only "how far along" after you stop unfinished task work.
struct FocusCard: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        if let ask = model.progressToAsk {
            ProgressAskCard(entry: ask.entry, item: ask.item)
        }
    }
}

/// v1.8: after you stop unfinished task work, once: how much is done, or how long is left.
struct ProgressAskCard: View {
    @Environment(AppModel.self) private var model
    let entry: Entry
    let item: WorkItem
    @State private var editing = false
    @State private var left = 30

    var body: some View {
        Card {
            HStack {
                Text("How far along is \(item.title)?").font(.subheadline.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 4)
                Button { withAnimation { model.answerProgress(item.id) } } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Skip")
            }
            HStack(spacing: 8) {
                ForEach(TaskProgress.Choice.allCases, id: \.self) { c in
                    Button(c.title) { withAnimation { model.answerProgress(item.id, choice: c) } }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                }
            }
            .font(.subheadline.weight(.medium))
            HStack(spacing: 16) {
                Button("Done") { withAnimation { model.complete(item.id) } }
                Button(editing ? "Cancel" : "Set Time Left") { editing.toggle() }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
            if editing {
                Stepper(value: $left, in: 5...600, step: 5) { LabeledContent("Time Left", value: minutesLabel(left)) }
                Button("Save") { withAnimation { model.answerProgress(item.id, left: left) } }.buttonStyle(.borderedProminent)
            }
        }
        .onAppear { left = max(5, (TaskProgress.remaining(item, entries: model.state.entries, now: Date()) + 4) / 5 * 5) }
    }
}

// MARK: - N7: one question at a time

struct QuestionCard: View {
    @Environment(AppModel.self) private var model
    let question: Inference
    @State private var other = ""
    @State private var typing = false
    private var isTyping: Bool { typing || model.questionReplyID == question.id }

    var body: some View {
        Card {
            CardHeader(title: question.questionText(now: Date(), calendar: model.cal) ?? "", symbol: "questionmark.bubble.fill", color: .purple)
            ForEach(question.evidence, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            HStack {
                ForEach(question.answers.filter { $0.plainKey != "somethingelse" }, id: \.self) { a in
                    Button(a) { withAnimation { model.resolveQuestion(question, a) } }.buttonStyle(.bordered)
                }
                Button("Something Else") {
                    typing = !isTyping
                    model.questionReplyID = nil
                }.buttonStyle(.borderless)
            }
            .font(.subheadline)
            if isTyping {
                HStack {
                    TextField("What happened?", text: $other).textFieldStyle(.roundedBorder)
                    Button("Send") {
                        let t = other
                        other = ""
                        typing = false
                        model.resolveQuestion(question, "Something else")
                        Task { await model.submit(t, source: .app, context: question.questionText(now: Date(), calendar: model.cal)) }
                    }
                    .disabled(other.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Button("Not now") { model.dismissQuestion(question) }.font(.caption).buttonStyle(.borderless).foregroundStyle(.secondary)
        }
    }
}

// MARK: - v1.3 C1: what were you doing, and assumed time to confirm (moved from Review)

struct GapsCard: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        let cal = Calendar.current
        let today = Days.dayInterval(now, cal)
        let slices = model.todaySlices(now)
        // Closed stretches only: the one running up to now is the Now card's question.
        let gaps = Goals.gaps(slices)
            .filter { $0.start >= today.start.addingTimeInterval(6 * 3600) && $0.end < now.addingTimeInterval(-60) }
        if !gaps.isEmpty {
            let tiles = model.startButtons(now: now).row.prefix(5)
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("What Were You Doing?")
                Card {
                    ForEach(Array(gaps.enumerated()), id: \.element.start) { i, g in
                        if i > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("\(g.start.hm) – \(g.end.hm)").font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(durationLabel(g.minutes)).font(.subheadline).foregroundStyle(.secondary)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(Array(tiles)) { b in
                                        let c = Theme.color(category: b.category, tree: model.state.categories)
                                        Button { model.logStretch(b.title, DateInterval(start: g.start, end: g.end)) } label: {
                                            Label(b.title, systemImage: b.symbol ?? Theme.symbol(category: b.category, tree: model.state.categories))
                                        }
                                        .buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius: 8)).tint(c).font(.caption.weight(.medium))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct AssumedCard: View {
    @Environment(AppModel.self) private var model
    let now: Date
    @State private var editing: DayEntry?

    /// A queue, oldest first: answer the front one and the next slides up.
    var body: some View {
        let assumed = TimeLog.confirmationQueue(model.todaySlices(now), now: now, tree: model.state.categories,
                                                schoolDay: model.isSchoolDay(now))
        if let d = assumed.first {
            let tree = model.state.categories
            let next = assumed.dropFirst().first
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("Did These Happen?", action: assumed.count > 1 ? "Yes to All" : nil) {
                    model.confirmAll(assumed)
                }
                PeekStack(remaining: assumed.count, next: next.map { "\($0.title) \($0.start.hm)" },
                          onLeft: { model.reject(d) }, onRight: { model.confirm(d) }) {
                    HStack(spacing: 12) {
                        IconTile(symbol: Theme.symbol(category: d.category, tree: tree), color: Theme.color(category: d.category, tree: tree))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(d.title).font(.body).lineLimit(1)
                            Text("\(d.start.hm) – \(d.end.hm)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { editing = d }
                        Spacer(minLength: 4)
                        Button { model.confirm(d) } label: { Image(systemName: "checkmark.circle.fill") }.foregroundStyle(.green)
                            .accessibilityLabel("Yes, \(d.title) happened")
                        Button { model.reject(d) } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(Color(.systemGray3))
                            .accessibilityLabel("No, \(d.title) didn't happen")
                    }
                    .font(.title2).buttonStyle(.borderless)
                    .id(d.id)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                }
                if assumed.count >= 3 {
                    Button("None of These") { withAnimation { model.rejectAll(assumed) } }
                        .font(.subheadline).buttonStyle(.borderless).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
            }
            .sheet(item: $editing) { EntrySheet(day: $0) }
        }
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

/// v1.5: places you keep going to, named one at a time (like Did These Happen?).
struct PlaceNameCard: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        let queue = model.placesToName
        if let p = queue.first {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader("What's This Place?")
                PeekStack(remaining: queue.count, next: queue.dropFirst().first.map { $0.address ?? $0.title }) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top) {
                            IconTile(symbol: "mappin.and.ellipse", color: .red)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.address ?? p.title).font(.body).lineLimit(2)
                                Text("You've been here \(p.visits) times").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button { withAnimation { model.skipNaming(p.id) } } label: { Image(systemName: "xmark") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).accessibilityLabel("Don't ask about this place")
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(suggestions(p), id: \.self) { s in
                                    Button(s) { save(p, s) }.buttonStyle(.bordered).buttonBorderShape(.roundedRectangle(radius: 8))
                                }
                            }
                        }
                        .font(.subheadline)
                        HStack {
                            TextField("Name", text: $name).focused($typing).submitLabel(.done)
                                .onSubmit { save(p, name) }
                            Button("Save") { save(p, name) }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    .id(p.id)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                }
            }
        }
    }

    private func suggestions(_ p: Place) -> [String] {
        var out = ["Home", "School"]
        if let poi = p.poi, poi != p.address { out.insert(poi, at: 0) }
        let taken = Set(model.state.placeBook.places.filter(\.confirmed).compactMap { $0.name?.lowercased() })
        return out.filter { !taken.contains($0.lowercased()) }
    }

    private func save(_ p: Place, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        withAnimation { model.renamePlace(p.id, t) }
        name = ""
        typing = false
    }
}

struct Drill: Identifiable { let id: String }

// MARK: - G4: Up Next

struct UpNextCard: View {
    @Environment(AppModel.self) private var model
    let now: Date
    @State private var clearing: WorkItem?
    @State private var showing: WorkItem?

    var body: some View {
        let cal = Calendar.current
        let end = Days.dayInterval(now, cal).end
        let blocks = model.state.plan.blocks.filter { $0.isStudy && $0.end > now && $0.start < end }
        let items = model.state.items
        let atRisk = Set(items.filter { $0.isOpen && model.state.taskHistory.atRisk($0) }.map(\.id))
        // H3: usually-dropped kinds first.
        let ordered = blocks.sorted { (atRisk.contains($0.itemId ?? UUID()) ? 0 : 1, $0.start) < (atRisk.contains($1.itemId ?? UUID()) ? 0 : 1, $1.start) }
        let tree = model.state.categories
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Up Next")
            Card {
                if ordered.isEmpty {
                    Text("Nothing else planned today").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(Array(ordered.enumerated()), id: \.element.id) { i, b in
                    let item = b.itemId.flatMap { id in items.first { $0.id == id } }
                    // Each task keeps the colour and kind symbol it has in Tasks, so two sessions of different tasks never look alike.
                    let color = item.map { Theme.color(for: $0, in: model.state) } ?? Theme.focus
                    if i > 0 { Divider().padding(.leading, 46) }
                    HStack(alignment: .center, spacing: 12) {
                        IconTile(symbol: item?.kind.symbol ?? "pencil.line", color: color, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.title).font(i == 0 ? .headline : .body).lineLimit(1)
                            Text("\(b.start.hm) – \(b.end.hm) · \(minutesLabel(b.minutes))")
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if let item {
                            Button { model.startTask(item) } label: { Image(systemName: "play.fill") }
                                .buttonStyle(.borderedProminent).buttonBorderShape(.circle).tint(color)
                                .accessibilityLabel("Start \(item.title)")
                            Menu {
                                Button("Done", systemImage: "checkmark") { model.complete(item.id) }
                                Button("Not Today", systemImage: "arrow.uturn.forward") { model.notToday(blockId: b.id) }
                                Button("Clear (not doing it)", systemImage: "xmark.circle") { clearing = item }
                                Button("Delete (made by mistake)", systemImage: "trash", role: .destructive) { model.delete(item.id) }
                            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .onTapGesture { showing = item }
                }
            }
        }
        .sheet(item: $clearing) { ClearSheet(item: $0) }
        .sheet(item: $showing) { i in NavigationStack { TaskDetailView(itemId: i.id) } }
    }
}

/// B1 / B2: when something started, on a wheel (the last 12 hours), with one-tap offsets.
struct StartTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let onPick: (Date) -> Void
    @State private var time: Date

    init(title: String, initial: Date, onPick: @escaping (Date) -> Void) {
        self.title = title
        self.onPick = onPick
        _time = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Started", selection: $time, in: Date().addingTimeInterval(-12 * 3600)...Date(), displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                }
                Section {
                    ForEach([5, 10, 15, 30], id: \.self) { m in
                        Button("\(m) Minutes Ago") { time = Date().addingTimeInterval(-Double(m) * 60) }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onPick(time); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// H5: Clear asks one optional why.
struct ClearSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: WorkItem

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(["No time", "Not needed", "Didn't want to"], id: \.self) { why in
                        Button(why) { model.clear(item.id, why: why); dismiss() }
                    }
                    Button("Just clear it") { model.clear(item.id, why: nil); dismiss() }
                } footer: {
                    Text("Cleared tasks are counted, so Productium learns which kinds need a smaller first step. Delete instead if it was made by mistake.")
                }
            }
            .navigationTitle("Clear \(item.title)?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

/// Alerts, most urgent first, as a queue: setup problems, the free build about to stop opening, then one decision per
/// deadline that doesn't fit (v1.8). Planner notes without an action are in Settings, not here.
struct AlertCard: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        let decisions = model.fitDecisions
        let setup = model.setupProblems
        if let p = setup.first {
            PeekStack(remaining: setup.count + decisions.count, next: setup.dropFirst().first?.title ?? decisions.first?.title,
                      onLeft: { model.dismissSetup(p) }, onRight: { model.fix(p) }) {
                VStack(alignment: .leading, spacing: 10) {
                    CardHeader(title: p.title, symbol: "exclamationmark.triangle.fill", color: .orange)
                    Text(p.message).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        Button(p.fixTitle) { model.fix(p) }
                        Button("Not Now") { withAnimation { model.dismissSetup(p) } }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                }
                .id(p.id)
            }
        } else if let expiry = model.signatureExpiry, expiry.timeIntervalSince(now) < 2 * 86400 {
            PeekStack(remaining: 1 + decisions.count, next: decisions.first?.title) {
                CardHeader(title: "Refresh Needed", symbol: "exclamationmark.triangle.fill", color: Theme.alert)
                Text("This build stops opening \(expiry.relativeDay) at \(expiry.hm). Refresh or reinstall it before then.")
                    .font(.subheadline)
            }
        } else if let d = decisions.first {
            PeekStack(remaining: decisions.count, next: decisions.dropFirst().first?.title, onLeft: { model.snooze(d) }) {
                FitDecisionView(decision: d, now: now)
                    .id(d.acknowledgeKey)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
        }
    }
}

/// v1.8: how short a deadline is, and the options in order, each saying whether it makes the work fit.
struct FitDecisionView: View {
    @Environment(AppModel.self) private var model
    let decision: FitDecision
    let now: Date
    @State private var outcomes: [FitDecisions.Outcome]?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(title: "Doesn't Fit", symbol: "exclamationmark.triangle.fill", color: decision.critical ? Theme.alert : .orange)
            Text(decision.message(now: now, calendar: model.cal)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Text("Your free time is already counted. Pick what to give up, or keep the plan as it is.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            // v1.8: the assumption this rests on, with Correct / Pin / Undo one tap away.
            if let cap = model.state.beliefs["study.schoolDayCapacity"] {
                NavigationLink { BeliefDetail(id: cap.id, fallback: cap) } label: {
                    Text("Assumes up to \(cap.display) of work on a school day (\(cap.confidence.title.lowercased())).")
                        .font(.footnote).multilineTextAlignment(.leading)
                }
                .buttonStyle(.borderless)
            }
            if let outcomes {
                ForEach(outcomes, id: \.option) { o in
                    Button { model.choose(o.option, for: decision) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(o.option.title).font(.subheadline.weight(.semibold))
                            Text(o.detail).font(.caption).foregroundStyle(o.restores ? Color.secondary : Color.orange)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityHint(o.detail)
                }
            } else {
                ProgressView().controlSize(.small)
            }
            HStack(spacing: 16) {
                Button("Keep Plan") { withAnimation { model.acknowledge(decision) } }
                Button("Not Today") { withAnimation { model.snooze(decision) } }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .task(id: decision) { outcomes = await model.fitOutcomes(decision) }
    }
}

/// The "Pause Before Scrolling" automation lands here (productium://gap): start what's planned, or go back for 10 min.
struct PauseSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let b = model.state.plan.blocks.first(where: { $0.isStudy && $0.end > Date() && $0.itemId != nil }) {
                    Section {
                        Button {
                            Friction.ended(by: .productium)
                            model.startNowOrNext()
                            dismiss()
                        } label: { Label("Start \(b.title)", systemImage: "play.fill") }
                    } footer: { Text("Planned \(b.start.relativeDay) at \(b.start.hm).") }
                }
                Section {
                    Button("Go Back to the App Anyway") {
                        Friction.grant(minutes: 10)
                        dismiss()
                    }
                    .foregroundStyle(.secondary)
                } footer: {
                    let mins = Friction.checkInMinutes
                    Text(mins.isEmpty ? "No pause for the next 10 minutes."
                         : "No pause for the next 10 minutes. If you're still in there after \(mins[0]) minutes, Productium will check in.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Paused")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { Friction.ended(by: .productium); dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
