import SwiftUI
import AudioToolbox
import ProductiumCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = 0
    @State private var showPause = false
    @State private var showGroup = false
    @State private var showSettings = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if Persistence.newerSchema != nil { NewerSaveView() } else { planner }
    }

    /// How far banners sit from the bottom: above the tab bar, and on iOS 26 above its accessory too.
    private var bannerInset: CGFloat {
        guard model.state.onboarded && !model.needsSetup else { return 16 }
        if #available(iOS 26.0, *) { return 120 }
        return 64
    }

    private var planner: some View {
        Group {
            if model.state.onboarded && !model.needsSetup {
                TabView(selection: $tab) {
                    TodayView(showGroup: $showGroup)
                        .tabItem { Label("Today", systemImage: "sun.max.fill") }.tag(0)
                    ScheduleView()
                        .tabItem { Label("Schedule", systemImage: "calendar.day.timeline.left") }.tag(1)
                    WhiteboardView(inTab: true)
                        .tabItem { Label("Board", systemImage: "rectangle.dashed") }.tag(2)
                    TasksView()
                        .tabItem { Label("Tasks", systemImage: "checklist") }.tag(3)
                    ReviewView(showSettings: $showSettings)
                        .tabItem { Label("Review", systemImage: "chart.bar.fill") }.tag(4)
                }
                .runningAccessory()
                .minimizingTabBar()
                .modifier(TestTextSize(size: model.testTextSize))
            } else {
                OnboardingView(updating: model.state.onboarded)
                    .modifier(TestTextSize(size: model.testTextSize))
            }
        }
        // Rewards and notices both sit above the tab bar and its accessory, stacked. A reward used to come in from the
        // top, over the large title and the top-right buttons; a notice used to cover the accessory's Pause and Stop.
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let m = model.rewardMoment {
                    RewardBanner(moment: m)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture { model.rewardMoment = nil }
                        .task(id: m.at) {
                            do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
                            withAnimation { model.rewardMoment = nil }
                        }
                }
                if let t = model.toast {
                    Notice(text: t, undo: model.toastUndo.map { id in { model.reopen(id); model.toast = nil; model.toastUndo = nil } }
                        ?? model.toastAction.map { action in { action(); model.toast = nil } })
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture { model.toast = nil; model.toastUndo = nil }
                        .task(id: t) {
                            do { try await Task.sleep(nanoseconds: model.toastUndo == nil && model.toastAction == nil ? 4_000_000_000 : 7_000_000_000) } catch { return }
                            withAnimation { model.toast = nil; model.toastUndo = nil }
                        }
                }
            }
            .padding(.bottom, bannerInset)
        }
        .sensoryFeedback(.success, trigger: model.rewardMoment) { _, new in new != nil }
        .animation(.spring(duration: 0.35), value: model.toast)
        .animation(.spring(duration: 0.35), value: model.rewardMoment)
        .sheet(isPresented: $showPause) { PauseSheet() }
        .sheet(isPresented: $showGroup) { GroupView().modifier(TestTextSize(size: model.testTextSize)) }
        .sheet(isPresented: Bindable(model).showShortcutsGuide) { ShortcutsGuideView(inSheet: true) }
        .onChange(of: model.deepLink) { _, link in open(link) }
        .onChange(of: model.state.onboarded) { open(model.deepLink) }
        .onAppear { open(model.deepLink) }
        .alert("The server has an updated backup", isPresented: Binding(
            get: { model.backupProposal != nil && !model.restoringBackupProposal },
            set: { _ in }
        ), presenting: model.backupProposal) { _ in
            Button("Decline", role: .cancel) { model.declineBackupProposal() }
            Button("Accept & Restore") { Task { await model.acceptBackupProposal() } }
        } message: { proposal in
            Text("Changed on \(proposal.date.formatted(date: .abbreviated, time: .shortened)). This replaces the current data on this device. A copy of your current data will be saved first.")
        }
        .task { TestHooks.shared.start(model) }
    }

    private func open(_ link: String?) {
        guard let link, model.state.onboarded else { return }
        showPause = false
        showGroup = link.hasPrefix("productium://group") || link.hasPrefix("productium://join")
        if link.hasPrefix("productium://week") || link.hasPrefix("productium://schedule") { tab = 1 }
        else if link.hasPrefix("productium://board") || link.hasPrefix("productium://whiteboard") { tab = 2 }
        else if link.hasPrefix("productium://tasks") { tab = 3 }
        else if link.hasPrefix("productium://review") || link.hasPrefix("productium://skills") { tab = 4; showSettings = false }
        else if link.hasPrefix("productium://settings") { tab = 4; showSettings = true }
        else if link.hasPrefix("productium://group") { tab = 0 }
        else if link.hasPrefix("productium://gap") { tab = 0; showPause = true }
        else if link.hasPrefix("productium://close") { tab = 0; model.showCloseDay = true }
        else if link.hasPrefix("productium://voice") { tab = 0; model.scrollTarget = "box"; model.voiceRequested = true }
        else if link.hasPrefix("productium://box") { tab = 0; model.scrollTarget = "box" }
        else if link.hasPrefix("productium://question") { tab = 0; model.showCloseDay = true }
        else if link.hasPrefix("productium://join") {
            tab = 0
            model.pendingInvite = link
        }
        else { tab = 0 }
        model.deepLink = nil
    }
}

/// state.json is from a newer Productium: nothing opens or saves until the app is updated.
private struct NewerSaveView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Update Productium", systemImage: "arrow.down.app")
        } description: {
            Text("This save is from a newer Productium. Update the app to open it.")
        }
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
                    Button("Keep Scrolling Anyway") {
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
            // Not "Paused": that's what a paused session says, and "the App" didn't say which one.
            .navigationTitle("Before You Scroll")
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { Friction.ended(by: .productium); dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

/// The test runner's text size, or the phone's. One view either way: an if/else here gave the tabs a new identity, so
/// switching sizes rebuilt them (and reloaded the Board's web view).
struct TestTextSize: ViewModifier {
    let size: DynamicTypeSize?
    func body(content: Content) -> some View {
        content.transformEnvironment(\.dynamicTypeSize) { if let size { $0 = size } }
    }
}

/// v2.1 §4.1: on iOS 26 the running session sits in the tab bar's accessory on every tab, the Board included; §10.2: the
/// floating tab bar shrinks as you scroll.
private extension View {
    @ViewBuilder func minimizingTabBar() -> some View {
        if #available(iOS 26.0, *) { tabBarMinimizeBehavior(.onScrollDown) } else { self }
    }

    @ViewBuilder func runningAccessory() -> some View {
        if #available(iOS 26.0, *) {
            tabViewBottomAccessory { RunningAccessory() }
        } else {
            self
        }
    }
}

private struct RunningAccessory: View {
    @Environment(AppModel.self) private var model
    @State private var showRunning = false

    var body: some View {
        HStack(spacing: 10) {
            if let r = model.running {
                Button { showRunning = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "record.circle").foregroundStyle(.orange)
                        Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(timerInterval: r.start...Date.distantFuture, countsDown: false).monospacedDigit().font(.subheadline)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows Done, Pause and when it started")
                Button { model.pauseRunning(source: "accessory") } label: { Image(systemName: "pause.fill") }
                    .accessibilityLabel("Pause")
                Button { model.stopRunning(source: "accessory") } label: { Image(systemName: "stop.fill") }
                    .accessibilityLabel("Stop")
            } else if let p = model.state.paused {
                // Paused from here: Resume takes Pause's place instead of the bar turning into Start Next.
                Button { showRunning = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                        Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text("Paused").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows Resume and Stop")
                Button { model.resumePaused(source: "accessory") } label: { Image(systemName: "play.fill") }
                    .accessibilityLabel("Resume")
                Button { model.clearPause() } label: { Image(systemName: "stop.fill") }
                    .accessibilityLabel("Stop")
            } else {
                Image(systemName: "flame.fill").foregroundStyle(model.litToday ? .orange : .secondary)
                    .accessibilityHidden(true)
                // A bare streak number didn't say what it counted.
                Text("\(model.streak) \(model.streak == 1 ? "day" : "days") · \(model.xpToday)/\(model.goalToday) XP")
                    .font(.subheadline).monospacedDigit().lineLimit(1)
                    .accessibilityLabel("\(model.streak) day streak, \(model.xpToday) of \(model.goalToday) XP today")
                Spacer(minLength: 4)
                Button("Start Next") { model.startNowOrNext() }.font(.subheadline.weight(.semibold))
            }
        }
        .padding(.horizontal, 14)
        .sheet(isPresented: $showRunning) { RunningSheet().modifier(TestTextSize(size: model.testTextSize)) }
    }
}

/// The running card's full controls (Done, Pause, Stop, when it started), from the accessory.
private struct RunningSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if let r = model.running {
                    RunningCard(entry: r).padding(16)
                } else if let p = model.state.paused {
                    PausedCard(paused: p, now: Date()).padding(16)
                }
            }
            .background(Theme.background)
            .navigationTitle(model.running == nil && model.state.paused != nil ? "Paused" : "Running")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
            .onChange(of: model.running == nil && model.state.paused == nil) { _, gone in if gone { dismiss() } }
        }
        .presentationDetents([.medium])
    }
}
