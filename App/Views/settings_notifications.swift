import SwiftUI
import UniformTypeIdentifiers
import Charts
import ProductiumCore

/// Every kind of prompt in one list, each with a severity (Off, Quiet, Live Activity, Notification, Alarm).
struct NotificationsSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        let on = model.state.integrations.notifications
        let alarms = model.state.integrations.alarms
        List {
            if !on {
                Section {
                    Button {
                        Task {
                            m.state.integrations.notifications = await NotificationService.requestAuthorization()
                            model.replan()
                        }
                    } label: { SettingsLabel(title: "Turn On Notifications", symbol: "bell.badge.fill", color: .red) }
                } footer: {
                    Text("Nothing below is sent until notifications are on. If you said no before, turn them on in Settings → Notifications → Productium.")
                }
            }

            Section {
                Toggle(isOn: Binding(get: { alarms }, set: { v in
                    Task {
                        m.state.integrations.alarms = v ? await AlarmService.requestAuthorization() : false
                        model.log(.alarm, "master", ["on": "\(m.state.integrations.alarms)"])
                        model.replan()
                        if v && !m.state.integrations.alarms { model.toast = "Alarms aren't allowed. Settings → Productium → Alarms." }
                    }
                })) {
                    SettingsLabel(title: "Alarms Allowed", symbol: "alarm.waves.left.and.right.fill", color: .orange)
                }
                .disabled(!alarmKitAvailable)
            }

            Section {
                ForEach(PromptKind.allCases, id: \.self) { k in
                    Picker(selection: Binding(get: { model.state.prefs.prompts[k] }, set: { m.state.prefs.prompts[k] = $0 })) {
                        ForEach(Severity.allCases, id: \.self) { sev in Text(sev.title).tag(sev) }
                    } label: {
                        Label(k.title, systemImage: k.symbol)
                    }
                    .pickerStyle(.menu)
                }
            } header: { Text("Each Kind") }

            Section {
                ForEach(NudgeLevel.allCases, id: \.self) { level in
                    Button { m.state.prefs.nudges.level = level } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: model.state.prefs.nudges.level == level ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(model.state.prefs.nudges.level == level ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(level.title).foregroundStyle(.primary)
                                Text(level.summary).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .accessibilityAddTraits(model.state.prefs.nudges.level == level ? .isSelected : [])
                }
                Toggle(isOn: $m.state.prefs.nudges.arrivingHome) {
                    SettingsLabel(title: "When You Get Home", symbol: "house.fill", color: .blue)
                }
                .disabled(!model.state.integrations.location)
            } header: { Text("How Much to Interrupt") }

            Section {
                if model.entryAlarmList.isEmpty { Text("None yet. Ask the box: “alarm at 6:40 on school days”.").foregroundStyle(.secondary) }
                ForEach(model.entryAlarmList) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.title)
                        Text(e.start.hm + (e.repeats.map { " · " + $0.days.text(model.cal) } ?? "") + (e.alert?.approved == true ? "" : " · waiting for Allow"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions { Button("Turn Off", role: .destructive) { model.removeAlarm(e) } }
                }
                ForEach(model.approvals.filter(\.addsAlarm)) { ApprovalRow(approval: $0) }
            } header: { Text("Your Alarms") }

            if on {
                Section {
                    let upcoming = model.comingUpNudges(now: Date())
                    if upcoming.isEmpty { Text("Nothing in the next 24 hours.").foregroundStyle(.secondary) }
                    ForEach(upcoming, id: \.id) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(n.at.hm).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n.title).font(.subheadline).lineLimit(1)
                                Text(n.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                } header: { Text("Coming Up") }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Notifications")
        .replanOnPrefsChange()
    }

    private var alarmKitAvailable: Bool {
        #if canImport(AlarmKit) && ENABLE_ALARMKIT
        if #available(iOS 26.1, *) { return true }
        #endif
        return false
    }
}
