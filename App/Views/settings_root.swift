import SwiftUI
import UniformTypeIdentifiers
import Charts
import ProductiumCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.state.prefs
        List {
            Section {
                NavigationLink { ClaudeSettings() } label: {
                    HStack(spacing: 14) {
                        IconTile(symbol: "bubble.left.and.bubble.right.fill", color: .teal, size: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Claude").font(.title3.weight(.semibold))
                            Text(claudeStatus).font(.subheadline).foregroundStyle(.secondary)
                            Text("\(model.usageLabel)\(model.paysInDollars ? "" : " tokens") used today")
                                .font(.subheadline).foregroundStyle(Theme.meter(model.usageFraction))
                        }
                    }
                    .padding(.vertical, 4)
                }
                NavigationLink { PastPromptsView() } label: {
                    LabeledContent { Text("\(model.state.archive.conversations.count)") } label: {
                        SettingsLabel(title: "Past Prompts", symbol: "tray.full.fill", color: .blue)
                    }
                }
            }

            Section {
                row("Sleep", "bed.double.fill", Theme.sleep, minutesLabel(p.sleepNeedMinutes, .long)) { SleepSettings() }
                row("Screen Time", "hourglass", Theme.screen, model.state.taper.targetMinutes.map { minutesLabel($0, .long) }) { ScreenTimeSettings() }
                row("Notifications", "bell.badge.fill", .red, model.state.integrations.notifications ? p.nudges.level.title : "Off") { NotificationsSettings() }
            }

            Section {
                row("Goals", "flag", .blue, "\(model.state.lifeGoals.filter { $0.parentId == nil }.count)") {
                    ScrollView { GoalsEditor().padding(16) }
                        .background(Theme.background)
                        .navigationTitle("Goals")
                }
                row("Categories", "square.grid.2x2.fill", .blue, "\(model.state.categories.nodes.count)") { CategoriesSettings() }
                row("Activities", "square.on.square", .mint, nil) { ActivitySettings() }
                row("Celebrations", "party.popper.fill", .pink, model.state.rewardSettings.level.title) { CelebrationSettings() }
            }

            Section {
                row("Connections", "link", .green, nil) { ConnectionSettings() }
                row("Shortcuts & Automations", "square.stack.3d.up.fill", .indigo, nil) { ShortcutsGuideView() }
                row("Places", "mappin.and.ellipse", .red, "\(model.state.placeBook.places.filter { $0.name != nil }.count)") { PlacesSettings() }
                row("What Productium Thinks", "brain.head.profile", .orange, nil) { ThinksView() }
                row("About You", "person.text.rectangle.fill", .teal, nil) { AboutYouView() }
            }

            Section {
                row("Backup & Restore", "externaldrive.fill", .gray, nil) { BackupSettings() }
                row("Keeping It Installed", "arrow.clockwise", .indigo,
                    UpdateChecker.shared.available.map { "\($0) available" } ?? "v\(UpdateChecker.installed)") { InstallSettings() }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Settings")
        .usageMeter()
    }

    private var claudeStatus: String {
        guard ClaudeClient.shared.isConfigured else { return "Not connected" }
        if model.aiProvider == .hackClub { return model.serverOnline == false ? "Offline. Check the internet connection." : "Hack Club AI" }
        switch model.serverOnline {
        case true?: return "Connected · \(ClaudeClient.shared.baseURL?.host ?? "")"
        case false?: return "Offline. Check the internet connection."
        case nil: return ClaudeClient.shared.baseURL?.host ?? "Server"
        }
    }

    private func row<D: View>(_ title: String, _ symbol: String, _ color: Color, _ value: String?,
                              @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink { dest() } label: {
            LabeledContent { Text(value ?? "") } label: { SettingsLabel(title: title, symbol: symbol, color: color) }
        }
    }
}

struct ConnectionSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        List {
            Section {
                toggle("Health", "heart.fill", .pink, model.state.integrations.health) { on in
                    var answered = !on
                    if on { do { try await HealthService.shared.requestAuthorization(); answered = true } catch {} }
                    m.state.integrations.health = on && answered
                    model.observeSleepIfOn()
                    await model.refresh(full: false, force: true)
                }
                toggle("Read Calendar", "calendar", .red, model.state.integrations.calendarImport) { on in
                    m.state.integrations.calendarImport = on ? await CalendarService.shared.requestAccess() : false
                    await model.refresh(full: false, force: true)
                }
                toggle("Write Plan to Calendar", "calendar.badge.plus", .red, model.state.integrations.calendarExport) { on in
                    m.state.integrations.calendarExport = on ? await CalendarService.shared.requestAccess() : false
                    model.replan()
                }
                toggle("Motion", "figure.walk.motion", .green, model.state.integrations.motion) { on in
                    m.state.integrations.motion = on ? await MotionService.shared.requestAccess() : false
                    await model.refresh(full: false, force: true)
                }
                toggle("Location", "location.fill", .blue, model.state.integrations.location) { on in
                    m.state.integrations.location = on
                    LocationService.shared.visitsWanted = on
                    if on { LocationService.shared.requestAlways() }
                    LocationService.shared.monitorVisits(on)
                    model.save()
                }
                toggle("Reminders", "checklist", .orange, model.state.integrations.reminders) { on in
                    m.state.integrations.reminders = on ? await ReminderService.shared.requestAccess() : false
                    await ReminderService.shared.sync(model)
                }
                if model.state.integrations.health {
                    LabeledContent("Health Status", value: model.healthStatus.title)
                }
            } footer: {
                Text("""
                Health: sleep (Watch or iPhone), workouts, steps, heart rate. Calendar: events become time the plan works around. \
                Motion: walks and rides log themselves. Location: each entry knows where it happened, places name themselves, and \
                Productium notices when your day differs from the plan. Reminders: your open tasks in a “Productium” list (its \
                widget, your Watch and Siri show them).
                """)
            }
            Section {
                toggle("Notifications", "bell.badge.fill", .red, model.state.integrations.notifications) { on in
                    m.state.integrations.notifications = on ? await NotificationService.requestAuthorization() : false
                    model.replan()
                }
            } footer: {
                Text("Full-screen alarms are in Settings → Alarms.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Connections")
    }

    private func toggle(_ title: String, _ symbol: String, _ color: Color, _ value: Bool,
                        _ set: @escaping @MainActor (Bool) async -> Void) -> some View {
        Toggle(isOn: Binding(get: { value }, set: { on in Task { await set(on) } })) {
            SettingsLabel(title: title, symbol: symbol, color: color)
        }
    }
}

struct AboutYouView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            TextEditor(text: $text)
                .font(.callout.monospaced())
                .padding(.horizontal, 12)
            Text("What Productium knows about you. Lines you write or change end in (you), and the AI never overwrites them. Stated lines come from what you tell the Inbox; Inferred and Patterns lines come from the weekly note, and are listed under What Productium Thinks → Changes.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(16)
        }
        .navigationTitle("About You")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { model.saveAboutMe(editedText: text); text = model.aboutMe.markdown }
                    .disabled(text == model.aboutMe.markdown)
            }
        }
        .onAppear {
            guard !loaded else { return }
            text = model.aboutMe.markdown
            loaded = true
        }
    }
}

struct InstallSettings: View {
    @Environment(AppModel.self) private var model
    @State private var updates = UpdateChecker.shared

    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: "\(UpdateChecker.installed) (\(UpdateChecker.build))")
                if let v = updates.available, let url = updates.latest.flatMap({ URL(string: $0.url) }) {
                    Link(destination: url) { Label("\(v.description) is available", systemImage: "arrow.down.circle.fill") }
                } else if updates.latest != nil {
                    Label("You're up to date", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
            } footer: {
                Text("Checked once a day against this app's public GitHub releases. Nothing about you is sent.")
            }
            if let e = model.signatureExpiry {
                Section { LabeledContent("Works Until", value: e.formatted(date: .abbreviated, time: .shortened)) }
            }
            Section {
                Text("Free signing lasts 7 days. SideStore re-signs it on your phone over Wi-Fi: open SideStore, connect LocalDevVPN, tap Refresh All.")
                Text("To make it automatic, add a daily Shortcuts automation with SideStore's “Refresh All Apps” action.")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Keeping It Installed")
        .navigationBarTitleDisplayMode(.inline)
        .task { await updates.checkIfDue() }
    }
}

struct TimePicker: View {
    var label: String
    @Binding var time: TimeOfDay
    var body: some View {
        DatePicker(label, selection: Binding(
            get: { Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date() },
            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); time = TimeOfDay(c.hour ?? 0, c.minute ?? 0) }),
                   displayedComponents: .hourAndMinute)
    }
}

struct CelebrationSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        List {
            Section {
                Picker("Celebrations", selection: $m.state.rewardSettings.level) {
                    ForEach(CelebrationLevel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Toggle("Sound", isOn: $m.state.rewardSettings.sound)
            } footer: {
                Text("Full: a banner when you finish focus, a task or the day's plan, and a bigger one for milestones and personal bests. Subtle: a light tap only. Off: nothing. Nothing is earned for just opening the app.")
            }
            let recent = model.state.rewards.moments.suffix(8).reversed()
            if !recent.isEmpty {
                Section("Lately") {
                    ForEach(Array(recent.enumerated()), id: \.offset) { _, r in
                        LabeledContent(r.title, value: r.at.formatted(.dateTime.month(.abbreviated).day()))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Celebrations")
        .onChange(of: model.state.rewardSettings) { _, _ in model.save() }
    }
}
