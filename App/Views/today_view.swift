import SwiftUI
import Charts
import UniformTypeIdentifiers
import ProductiumCore

// Today is "now", top to bottom (v2.1 §10.2): the streak and today's XP, mood in the morning, what's paused (what's
// running is in the tab bar's accessory on iOS 26, a card before it), one alert at most,
// the queue (with "When you're ahead"), today's drafts, the Box, the quests, Confirm Today in the evening, then Start /
// Switch To and mood. How the day and week went is Review.

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Binding var showGroup: Bool
    @State private var now = Date()
    /// The cards below the box recompute the day's log; they refresh every 30 s, but not while you type.
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    // §9, Darsh: mood is the morning's first tap; later it waits at the bottom.
                    let morning = (4..<12).contains(model.cal.component(.hour, from: now))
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
                            .id("top")
                            TodayHeader(now: now)
                            if morning { MoodButtons(now: now) }
                            // On iOS 26 what's running lives in the tab bar's accessory (tap it for the full controls).
                            if let r = model.running {
                                if #available(iOS 26.0, *) {} else { RunningCard(entry: r) }
                            } else if let p = model.state.paused { PausedCard(paused: p, now: now) }
                            // One alert at most: the most pressing thing waiting on you.
                            if let stop = model.state.runaway {
                                RunawayCard(stop: stop)
                            } else if model.hasAlert(now: now) {
                                AlertCard(now: now)
                            } else if let a = model.approvals.first(where: { $0.turnId == nil }) {
                                Card { ApprovalRow(approval: a) }
                            }
                            CheckCard()
                        }
                        if let feel = model.feelToAsk {
                            SessionFeelCard(entry: feel)
                        } else if let ask = model.progressToAsk {
                            ProgressAskCard(item: ask.item)
                        }
                        BudgetCard(now: now).id("upnext")
                        DraftsCard(now: now).id("gaps")
                        DetailsMention(now: now)
                        DumpBox().id("box")
                        QuestsCard()
                        KeepInstalledCard()
                        CloseDayCard(now: now).id("tomorrow")
                        StartList(now: now).id("grid")
                        if !morning { MoodButtons(now: now) }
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
                    Button("Group", systemImage: "person.2") { showGroup = true }
                }
            }
            .sheet(isPresented: Bindable(model).showCloseDay) { CloseDaySheet().modifier(TestTextSize(size: model.testTextSize)) }
        }
    }
}
