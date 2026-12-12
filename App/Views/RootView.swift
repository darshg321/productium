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

    private var planner: some View {
        Group {
            if model.state.onboarded && !model.needsSetup {
                TabView(selection: $tab) {
                    TodayView(showGroup: $showGroup)
                        .tabItem { Label("Today", systemImage: "sun.max.fill") }.tag(0)
                    ScheduleView()
                        .tabItem { Label("Schedule", systemImage: "calendar.day.timeline.left") }.tag(1)
                    TasksView()
                        .tabItem { Label("Tasks", systemImage: "checklist") }.tag(2)
                    ReviewView(showSettings: $showSettings)
                        .tabItem { Label("Review", systemImage: "chart.bar.fill") }.tag(3)
                }
            } else {
                OnboardingView(updating: model.state.onboarded)
            }
        }
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Notice(text: t, undo: model.toastUndo.map { id in { model.reopen(id); model.toast = nil; model.toastUndo = nil } }
                    ?? model.toastAction.map { action in { action(); model.toast = nil } })
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { model.toast = nil; model.toastUndo = nil }
                    .task(id: t) {
                        do { try await Task.sleep(nanoseconds: model.toastUndo == nil && model.toastAction == nil ? 4_000_000_000 : 7_000_000_000) } catch { return }
                        withAnimation { model.toast = nil; model.toastUndo = nil }
                    }
            }
        }
        .overlay(alignment: .top) {
            if let m = model.rewardMoment {
                RewardBanner(moment: m)
                    .overlay(alignment: .top) {
                        if m.intensity == .big && !reduceMotion { ConfettiView().frame(height: 420).offset(y: -40) }
                    }
                    .padding(.top, 8)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .onTapGesture { model.rewardMoment = nil }
                    .task(id: m.at) {
                        do { try await Task.sleep(nanoseconds: UInt64(m.intensity == .big ? 5 : m.intensity == .medium ? 3 : 2) * 1_000_000_000) } catch { return }
                        withAnimation { model.rewardMoment = nil }
                    }
            }
        }
        .sensoryFeedback(.success, trigger: model.rewardMoment) { _, new in new != nil && new!.intensity >= .small }
        .onChange(of: model.rewardMoment) { _, new in
            if new != nil, model.state.rewardSettings.sound { AudioServicesPlaySystemSound(1057) }
        }
        .animation(.spring(duration: 0.35), value: model.toast)
        .animation(.spring(duration: 0.35), value: model.rewardMoment)
        .sheet(isPresented: $showPause) { PauseSheet() }
        .sheet(isPresented: $showGroup) { GroupView() }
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
        else if link.hasPrefix("productium://tasks") { tab = 2 }
        else if link.hasPrefix("productium://review") || link.hasPrefix("productium://skills") { tab = 3; showSettings = false }
        else if link.hasPrefix("productium://settings") { tab = 3; showSettings = true }
        else if link.hasPrefix("productium://group") { tab = 0 }
        else if link.hasPrefix("productium://gap") { tab = 0; showPause = true }
        else if link.hasPrefix("productium://question") {
            tab = 0
            model.questionReplyID = model.state.inference.pending.first?.id
        }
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
