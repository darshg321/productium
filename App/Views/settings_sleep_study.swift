import SwiftUI
import UniformTypeIdentifiers
import Charts
import ProductiumCore

struct SleepSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        List {
            Section {
                Stepper(value: $m.state.prefs.sleepNeedMinutes, in: 450...600, step: 15) {
                    LabeledContent("Sleep need", value: minutesLabel(model.state.prefs.sleepNeedMinutes, .long))
                }
                Toggle("Plan Sleep", isOn: Binding(
                    get: { model.state.prefs.planSleep ?? (model.state.prefs.assumeRoutines != false) },
                    set: { model.state.prefs.planSleep = $0 }
                ))
                Toggle("Assume Daily Routines", isOn: Binding(
                    get: { model.state.prefs.assumeRoutines != false },
                    set: { model.state.prefs.assumeRoutines = $0 }
                ))
                if model.state.prefs.assumeRoutines != false {
                    Stepper(value: $m.state.prefs.windDownMinutes, in: 15...60, step: 5) {
                        LabeledContent("Wind-down", value: minutesLabel(model.state.prefs.windDownMinutes, .long))
                    }
                }
            } footer: {
                Text("Teens need 8–10 hours (AASM).")
            }
            Section {
                Toggle("Work Back from First Class", isOn: $m.state.prefs.autoWake)
                if !model.state.prefs.autoWake {
                    TimePicker(label: "School-Day Wake", time: $m.state.prefs.schoolDayWake)
                } else if let w = model.state.plan.wakePlans.first(where: { $0.firstCommitment != nil && $0.wake > Date() }) {
                    // The wake the plan actually uses, and one tap to keep it.
                    let c = model.cal.dateComponents([.hour, .minute], from: w.wake)
                    LabeledContent("Planned Wake", value: "\(w.wake.formatted(.dateTime.weekday(.abbreviated))) \(w.wake.hm)")
                    Button("Use \(w.wake.hm) on School Days") {
                        m.state.prefs.schoolDayWake = TimeOfDay(c.hour ?? 7, c.minute ?? 0)
                        m.state.prefs.autoWake = false
                    }
                }
                TimePicker(label: "Free-Day Wake", time: $m.state.prefs.freeDayWake)
            } header: { Text("Wake Up") } footer: {
                Text("Keeping free-day wake within about an hour of school days avoids “social jet lag”. You can also say “wake up at 7:30 on school days” in the box.")
            }
            Section {
                let r = model.state.healthReads
                if model.state.integrations.health, r.lastSuccess != nil, (r.lastSleepSamples ?? 0) == 0 {
                    Label("Productium can't read sleep from Health", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("Check that it's allowed: in Health, tap your picture → Apps → Productium and turn everything on (after a reinstall this starts off). If Health has no sleep at all, tap Browse → Sleep → Set Up Sleep Schedule. Until then nights are estimated from your phone.")
                        .font(.subheadline)
                    Button("Open Health") { if let u = URL(string: "x-apple-health://") { UIApplication.shared.open(u) } }
                }
                LabeledContent("Source", value: r.lastSleepSource ?? "Nothing measured yet")
                LabeledContent("Last read", value: r.lastSuccess.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never")
                if let n = r.lastSleepSamples { LabeledContent("Sleep samples", value: "\(n)") }
                if let e = r.lastError, let at = r.lastErrorAt, at > (r.lastSuccess ?? .distantPast) {
                    Label("Last read failed \(at.hm): \(e)", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            } header: { Text("Where Sleep Comes From") } footer: {
                Text("An Apple Watch gives sleep stages; an iPhone alone gives time in bed (Sleep schedule). With neither, sleep is estimated from when the phone went still, and you're asked to confirm it in the morning. A read that finds nothing never wipes a night.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Sleep")
        .replanOnPrefsChange()
    }
}

/// Replans once a burst of preference changes settles (a held stepper is one replan), and on leaving if one waits.
private struct ReplanOnPrefsChange: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var pendingReplan: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onChange(of: model.state.prefs) { _, _ in
                pendingReplan?.cancel()
                pendingReplan = Task { @MainActor in
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    pendingReplan = nil
                    model.replan()
                }
            }
            .onDisappear {
                guard let pendingReplan else { return }
                pendingReplan.cancel()
                self.pendingReplan = nil
                model.replan()
            }
    }
}

extension View {
    func replanOnPrefsChange() -> some View { modifier(ReplanOnPrefsChange()) }
}

struct StudySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                Stepper(value: Binding(get: { DailyGoal.xp(model.state.prefs) }, set: { model.setDailyGoal($0) }), in: 15...480, step: 15) {
                    LabeledContent("Daily Goal", value: DailyGoal.title(DailyGoal.xp(model.state.prefs)))
                }
                NavigationLink { TermsSettings() } label: {
                    LabeledContent("Terms", value: "\(model.state.prefs.terms?.count ?? 0)")
                }
            } footer: {
                Text("Sleep is only cut when you choose it for a deadline that doesn't fit, and never below 5.5 hours.")
            }
            if !model.state.plan.warnings.isEmpty {
                Section("Planner Notes") {
                    ForEach(model.state.plan.warnings, id: \.self) { w in
                        Text(w.message).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                NavigationLink { ThinksView() } label: { Label("How Much You Study, Learned", systemImage: "brain.head.profile") }
            } footer: {
                Text("Productium learns how much you actually get done on school and free days, the free time you keep, and your focus length. Tell the Inbox if it's wrong (“I can do about 2 hours on school days”).")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Study")
        .replanOnPrefsChange()
    }
}
