import SwiftUI
import Charts
import UniformTypeIdentifiers
import ProductiumCore

// Today is "now", top to bottom: what's running or paused, the box, anything waiting on you, Tomorrow (from wind-down
// on), Next, Start / Switch To, mood, then Catch Up. How the day and week went is Review.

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
                        if let ask = model.progressToAsk { ProgressAskCard(item: ask.item) }
                        if let brief = model.tomorrowBrief(now: now) { TomorrowCard(brief: brief).id("tomorrow") }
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
        }
    }
}
