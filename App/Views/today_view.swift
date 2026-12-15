import SwiftUI
import Charts
import UniformTypeIdentifiers
import ProductiumCore

// Today is "now", top to bottom (v2.0 §5.11): the streak and today's XP (v2.1 §6), what's running or paused, the Box,
// one alert at most, the budget ring with its queue and "When you're ahead", the gaps to label, Close the Day in the
// evening, then Start / Switch To. How the day and week went is Review.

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
                            TodayHeader(now: now)
                            if let r = model.running { RunningCard(entry: r) } else if let p = model.state.paused { PausedCard(paused: p, now: now) }
                            DumpBox()
                            // One alert at most: the most pressing thing waiting on you.
                            if let stop = model.state.runaway {
                                RunawayCard(stop: stop)
                            } else if model.hasAlert(now: now) {
                                AlertCard(now: now)
                            } else if let a = model.approvals.first(where: { $0.turnId == nil }) {
                                Card { ApprovalRow(approval: a) }
                            } else if let q = model.state.inference.pending.first {
                                QuestionCard(question: q)
                            }
                        }
                        if let feel = model.feelToAsk {
                            SessionFeelCard(entry: feel)
                        } else if let ask = model.progressToAsk {
                            ProgressAskCard(item: ask.item)
                        }
                        BudgetCard(now: now).id("upnext")
                        GapStrip(now: now).id("gaps")
                        CloseDayCard(now: now).id("tomorrow")
                        StartList(now: now).id("grid")
                        MoodButtons(now: now)
                        CatchUpCard(now: now)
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
            .sheet(isPresented: Bindable(model).showCloseDay) { CloseDaySheet() }
        }
    }
}
