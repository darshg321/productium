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
                        }
                    }
                    .padding(.vertical, 4)
                }
                NavigationLink { PastPromptsView() } label: {
                    LabeledContent { Text("\(model.state.archive.conversations.count)") } label: {
                        SettingsLabel(title: "Past Prompts", symbol: "tray.full.fill", color: .blue)
                    }
                }
                NavigationLink { UsageView(inSheet: false) } label: {
                    LabeledContent { Text("\(model.usageLabel) today") } label: {
                        SettingsLabel(title: "AI Usage", symbol: "gauge.with.dots.needle.33percent", color: Theme.meter(model.usageFraction))
                    }
                }
            }

            Section {
                row("Sleep", "bed.double.fill", Theme.sleep, durationLabel(p.sleepNeedMinutes)) { SleepSettings() }
                row("Screen Time", "hourglass", Theme.screen, model.state.taper.targetMinutes.map { durationLabel($0) }) { ScreenTimeSettings() }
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

struct ClaudeSettings: View {
    @Environment(AppModel.self) private var model
    @State private var serverKey = ClaudeClient.shared.apiKey ?? ""
    @State private var check: ClaudeClient.Check?
    @State private var testing = false

    var body: some View {
        List {
            Section {
                LabeledContent("Server", value: ProductiumServer.host)
                SecureField("API key (cs_…)", text: $serverKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("Server") } footer: {
                Text("The Productium server passes Claude requests on and keeps the leaderboard and a sealed copy of your backups. Your API key is the one you were given.")
            }

            Section {
                Button {
                    ClaudeClient.shared.apiKey = serverKey.trimmingCharacters(in: .whitespaces)
                    testing = true
                    Task {
                        check = await ClaudeClient.shared.verify()
                        model.serverOnline = check != .unreachable
                        testing = false
                        await model.refreshServerUsage()
                    }
                } label: {
                    HStack {
                        Text("Save & Test")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(testing)
                if let c = check {
                    switch c {
                    case .ok: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .badKey: Label("The server didn't accept that key", systemImage: "key.slash").foregroundStyle(Theme.alert)
                    case .unreachable: Label("Couldn't reach the server", systemImage: "wifi.exclamationmark").foregroundStyle(Theme.alert)
                    }
                }
            } footer: {
                Text("Testing uses no tokens.")
            }

            Section {
                LabeledContent("Inbox and Whiteboard", value: AIFeature.box.route.title)
                LabeledContent("In the background", value: AIFeature.refine.route.title)
            } header: { Text("Model") } footer: {
                Text("What you type is read by Sonnet at low effort, so it answers quickly. Opus only runs in the background, after your task is already saved: a second look at a task's steps and the weekly review. If it's unavailable, what you saved stays as it is.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Claude")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct UsageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var inSheet = true

    var body: some View {
        if inSheet {
            NavigationStack {
                content
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
            .presentationDetents([.medium, .large])
        } else {
            content
        }
    }

    private var content: some View {
        @Bindable var m = model
        let cal = Calendar.current
        let now = Date()
        let ledger = model.state.usage
        let today = ledger.total(on: now, calendar: cal)
        let dollars = model.paysInDollars
        let f = model.usageFraction
        let week = ledger.daily(lastDays: 7, now: now, calendar: cal)
        return List {
            ProviderSection()

            Section {
                HStack(spacing: 18) {
                    ZStack {
                        Circle().stroke(Color(.tertiarySystemFill), lineWidth: 8)
                        Circle().trim(from: 0, to: min(1, max(0.001, f)))
                            .stroke(Theme.meter(f), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((f * 100).rounded()))%").font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        BigValue(value: dollars ? dollarsLabel(model.dollarsToday) : tokensLabel(today.counted),
                                 unit: dollars ? "spent today" : "output tokens today")
                        Text(dollars ? "of a \(dollarsLabel(HackClubAI.dailyDollars)) daily limit" : "of a \(tokensLabel(ledger.dailyBudget)) daily budget")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
                if dollars {
                    Chart {
                        ForEach(ledger.dailyDollars(lastDays: 7, now: now, calendar: cal), id: \.day) { d in
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Dollars", d.dollars))
                                .foregroundStyle(Theme.meter(d.dollars / HackClubAI.dailyDollars).gradient)
                                .cornerRadius(3)
                        }
                        RuleMark(y: .value("Limit", HackClubAI.dailyDollars))
                            .foregroundStyle(.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                    .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                    .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                    .frame(height: 120)
                    .padding(.vertical, 4)
                } else {
                Chart {
                    ForEach(week, id: \.day) { d in
                        BarMark(x: .value("Day", d.day, unit: .day), y: .value("Tokens", d.tokens))
                            .foregroundStyle(Theme.meter(Double(d.tokens) / Double(max(1, ledger.dailyBudget))).gradient)
                            .cornerRadius(3)
                    }
                    RuleMark(y: .value("Budget", ledger.dailyBudget))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                .frame(height: 120)
                .padding(.vertical, 4)
                }
            } footer: {
                if dollars {
                    Text("What Hack Club AI charges for each request, from its prices and the tokens used. Last 7 days: "
                         + "\(dollarsLabel(ledger.dailyDollars(lastDays: 7, now: now, calendar: cal).reduce(0) { $0 + $1.dollars })).")
                } else {
                    Text("Counts the tokens Claude writes, including its hidden thinking. Last 7 days: "
                         + "\(tokensLabel(ledger.total(lastDays: 7, now: now, calendar: cal).counted)).")
                }
            }

            Section {
                if dollars {
                    let parts = ledger.dollarsByFeature(on: now, calendar: cal)
                    if parts.isEmpty { Text("No AI used yet today.").foregroundStyle(.secondary) }
                    ForEach(parts, id: \.feature) { p in
                        LabeledContent {
                            Text("\(dollarsLabel(p.dollars)) · \(p.requests)×").monospacedDigit()
                        } label: {
                            SettingsLabel(title: p.feature.title, symbol: Theme.symbol(for: p.feature), color: Theme.color(for: p.feature))
                        }
                    }
                } else {
                    let parts = ledger.byFeature(on: now, calendar: cal)
                    if parts.isEmpty { Text("No AI used yet today.").foregroundStyle(.secondary) }
                    ForEach(parts, id: \.feature) { p in
                        LabeledContent {
                            Text("\(tokensLabel(p.tokens)) · \(p.requests)×").monospacedDigit()
                        } label: {
                            SettingsLabel(title: p.feature.title, symbol: Theme.symbol(for: p.feature), color: Theme.color(for: p.feature))
                        }
                    }
                }
            } header: { Text("Today") }

            if dollars {
                Section {
                    LabeledContent("Daily limit", value: dollarsLabel(HackClubAI.dailyDollars))
                } header: { Text("Budget") } footer: {
                    Text("Once today's \(dollarsLabel(HackClubAI.dailyDollars)) is spent, everything that uses AI, the box included, waits until tomorrow.")
                }
            } else {
                Section {
                    Stepper(value: $m.state.usage.dailyBudget, in: 1_000...100_000, step: 1_000) {
                        LabeledContent("Daily budget", value: tokensLabel(model.state.usage.dailyBudget))
                    }
                    Toggle("Pause background AI over budget", isOn: $m.state.usage.pauseBackgroundOverBudget)
                } header: { Text("Budget") } footer: {
                    Text("The box always works. Project steps and the weekly note wait until tomorrow once the budget is spent.")
                }

                SubscriptionSection()
            }

            if !dollars {
            Section {
                if let u = model.serverUsage {
                    LabeledContent("Today (server day, UTC)", value: "\(tokensLabel(u.todayTokens)) · \(u.todayRequests)×")
                    LabeledContent("Last 7 days", value: tokensLabel(u.weekTokens))
                    if let d = u.key?.daily, let r = u.key?.rpm {
                        LabeledContent("Key limits", value: "\(r)/min · \(d)/day")
                    }
                    if let t = u.key?.tokens_daily, t > 0 {
                        LabeledContent("Token limit", value: "\(tokensLabel(u.key?.tokens_today ?? 0)) of \(tokensLabel(t)) today")
                    }
                    if let t = u.key?.tokens_weekly, t > 0 {
                        LabeledContent("Weekly token limit", value: "\(tokensLabel(u.key?.tokens_week ?? 0)) of \(tokensLabel(t))")
                    }
                } else {
                    Text(ClaudeClient.shared.isConfigured ? "Loading…" : "Connect Claude to see the server's count.")
                        .foregroundStyle(.secondary)
                }
            } header: { Text("Server") } footer: {
                Text("Output tokens claude-server counted for this key. Cached answers count there but use no subscription tokens.")
            }
            }

            let recent = Array(ledger.records.suffix(8).reversed())
            Section {
                ForEach(recent, id: \.at) { r in
                    NavigationLink {
                        if let c = model.call(r.callId) { AICallDetailView(call: c) }
                        else { ContentUnavailableView("Not kept", systemImage: "doc.text.magnifyingglass",
                                                      description: Text("This request is older than the saved log, or from before it existed.")) }
                    } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: Theme.symbol(for: r.feature), color: Theme.color(for: r.feature), size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.feature.title).font(.subheadline)
                                Text("\(r.at.relativeDay.capitalized), \(r.at.hm) · \(r.model)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                if let cost = HackClubAI.dollars(model: r.model, tokens: r.tokens) {
                                    Text(dollarsLabel(cost)).font(.subheadline.monospacedDigit())
                                    Text("\(tokensLabel(r.tokens.counted)) out").font(.caption2).foregroundStyle(.secondary)
                                } else {
                                    Text(tokensLabel(r.tokens.counted)).font(.subheadline.monospacedDigit())
                                    Text("out").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                NavigationLink {
                    AICallListView()
                } label: {
                }
            } header: { Text("Recent Requests") } footer: {
                Text("Tap one to see the exact prompt that was sent and the reply that came back, failed ones included.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("AI Usage")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.refreshServerUsage() }
        .task {
            while !Task.isCancelled {
                await model.refreshSubscription()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        .onChange(of: model.state.usage.dailyBudget) { _, _ in model.save() }
        .onChange(of: model.state.usage.pauseBackgroundOverBudget) { _, _ in model.save() }
    }
}

/// v1.7.4: where Claude runs. Hack Club AI uses the same model, and its budget is dollars, not tokens.
struct ProviderSection: View {
    @Environment(AppModel.self) private var model
    @State private var key = ClaudeClient.shared.hackClubKey ?? ""
    @State private var check: ClaudeClient.Check?
    @State private var testing = false

    var body: some View {
        @Bindable var m = model
        Section {
            Picker("Claude runs on", selection: $m.aiProvider) {
                ForEach(AIProvider.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if model.aiProvider == .hackClub {
                SecureField("Hack Club AI key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    ClaudeClient.shared.hackClubKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    testing = true
                    Task {
                        check = await ClaudeClient.shared.verifyHackClub()
                        model.serverOnline = check != .unreachable
                        testing = false
                    }
                } label: {
                    HStack {
                        Text("Save & Test")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(testing)
                if let c = check {
                    switch c {
                    case .ok: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .badKey: Label("Hack Club AI didn't accept that key", systemImage: "key.slash").foregroundStyle(Theme.alert)
                    case .unreachable: Label("Couldn't reach Hack Club AI", systemImage: "wifi.exclamationmark").foregroundStyle(Theme.alert)
                    }
                }
                LabeledContent("Model", value: HackClubAI.model(for: AIFeature.box.route.model))
                Link("Hack Club AI docs", destination: HackClubAI.docsURL)
            }
        } header: { Text("Provider") } footer: {
            Text(model.aiProvider == .hackClub
                 ? "The same model at the same effort, through ai.hackclub.com. Usage is counted in dollars, up to \(dollarsLabel(HackClubAI.dailyDollars)) a day. Backups and the leaderboard still use the Productium server."
                 : "Claude runs through the Productium server, counted in tokens.")
        }
    }
}

struct SleepSettings: View {
    @Environment(AppModel.self) private var model
    @State private var pendingReplan: Task<Void, Never>?

    var body: some View {
        @Bindable var m = model
        List {
            Section {
                Stepper(value: $m.state.prefs.sleepNeedMinutes, in: 450...600, step: 15) {
                    LabeledContent("Sleep need", value: durationLabel(model.state.prefs.sleepNeedMinutes))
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
                        LabeledContent("Wind-down", value: "\(model.state.prefs.windDownMinutes) min")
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
                    // v1.6 G1: the wake the plan actually uses, and one tap to keep it.
                    let c = Calendar.current.dateComponents([.hour, .minute], from: w.wake)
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
                    Label("Last read failed \(at.formatted(date: .omitted, time: .shortened)): \(e)", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            } header: { Text("Where Sleep Comes From") } footer: {
                Text("An Apple Watch gives sleep stages; an iPhone alone gives time in bed (Sleep schedule). With neither, sleep is estimated from when the phone went still, and you're asked to confirm it in the morning. A read that finds nothing never wipes a night.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Sleep")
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

struct StudySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                Stepper(value: Binding(get: { model.state.prefs.dailyWorkTarget ?? 60 },
                                       set: { model.state.prefs.dailyWorkTarget = $0 }), in: 15...480, step: 15) {
                    LabeledContent("Daily Work Target", value: durationLabel(model.state.prefs.dailyWorkTarget ?? 60))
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
        .onChange(of: model.state.prefs) { _, _ in model.replan() }
    }
}

struct ScreenTimeSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if let seen = model.appLiteralSeen, Date().timeIntervalSince(seen) < 2 * 86400 {
                Section {
                    Label("The old “Opened an App” automation is still on", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.alert).font(.subheadline.weight(.semibold))
                    Text("It can't tell apps apart (last ran \(seen.relativeDay) at \(seen.hm)). In Shortcuts → Automation, delete it, then set up the automations below.")
                        .font(.subheadline)
                }
            }
            Section {
                ForEach(Recipe.scrolling) { r in NavigationLink { RecipeView(recipe: r) } label: { RecipeRow(recipe: r) } }
            } header: { Text("Automations") } footer: {
                Text("Each kind of app gets two automations: one when its apps open, one when they close. For scrolling apps, the pause is the one that opens.")
            }
            let log = Friction.log
            Section {
                ForEach(AppKind.allCases, id: \.self) { k in
                    LabeledContent(k.title, value: heard(k, log))
                }
            } header: { Text("Working?") } footer: {
                Text("Open one of the apps for a few seconds, then come back: its kind shows when it opened and closed.")
            }
            if let d = log.today(Date(), calendar: .current) {
                Section {
                    LabeledContent("Opened", value: "\(d.opens)×")
                    LabeledContent("Paused", value: "\(d.pauses)×")
                    if log.measuresClosing || !model.appMinutesToday().isEmpty {
                        let apps = model.appMinutesToday()
                        let scrolling = apps.filter { model.appKind($0.app) == CategoryTree.scrolling }.reduce(0) { $0 + $1.minutes }
                        LabeledContent("Scrolling", value: durationLabel(scrolling))
                        LabeledContent("All apps", value: durationLabel(apps.reduce(0) { $0 + $1.minutes }))
                    }
                } header: { Text("Today") } footer: {
                    Text("“App is closed” can miss going Home or locking the phone, so a session with no clear end counts as your usual length (marked estimated), never the whole evening.")
                }
            }
            Section {
                NavigationLink { ScrollingAppsView() } label: {
                    LabeledContent("Scrolling Apps", value: "\(model.state.scrollingApps.values.filter { $0 }.count) on")
                }
            } footer: {
                Text("This list, not a guess, decides what counts as scrolling in Review, the rings and the plan. Each scrolling app gets its own category under Scrolling; messaging apps go under Messaging.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Screen Time")
        .onChange(of: model.state.prefs) { _, _ in model.replan() }
    }

    private func heard(_ k: AppKind, _ log: ScrollLog) -> String {
        let h = log.lastHeard(k)
        guard let opened = h.opened else { return "Not set up" }
        let closed = h.closed.map { "closed \($0.hm)" } ?? "never closed"
        return "opened \(opened.relativeDay) \(opened.hm) · \(closed)"
    }
}

struct ScrollingAppsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let apps = model.state.scrollingApps.keys.sorted { a, b in
            let x = model.state.scrollingApps[a] == true, y = model.state.scrollingApps[b] == true
            return x != y ? x : a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
        List {
            if apps.isEmpty {
                Section { Text("Apps show up here once a Shortcuts automation reports them.") }
            } else {
                Section {
                    ForEach(apps, id: \.self) { name in
                        Toggle(isOn: Binding(get: { model.state.scrollingApps[name] ?? false }, set: { model.setScrolling(name, $0) })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name)
                                if model.state.scrollingApps[name] != true && AppKinds.isMessaging(name) {
                                    Text("Messaging").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("On means it counts as scrolling (Scrolling › the app). Social and video start on; messaging apps count as Messaging; you decide about browsers. Apps you name in a Shortcuts action show up here too.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Scrolling Apps")
    }
}

/// v1.3 E: every kind of prompt in one list, each with a severity (Off, Quiet, Live Activity, Notification, Alarm).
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
                        Text(e.start.hm + (e.repeats.map { " · " + $0.days.text(.current) } ?? "") + (e.alert?.approved == true ? "" : " · waiting for Allow"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions { Button("Turn Off", role: .destructive) { model.removeAlarm(e) } }
                }
                ForEach(model.approvals.filter(\.addsAlarm)) { ApprovalRow(approval: $0) }
            } header: { Text("Your Alarms") }

            if on {
                Section {
                    let upcoming = NudgePlanner.plan(model.nudgeInput()).prefix(10)
                    if upcoming.isEmpty { Text("Nothing in the next 24 hours.").foregroundStyle(.secondary) }
                    ForEach(Array(upcoming), id: \.id) { n in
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
        .onChange(of: model.state.prefs) { _, _ in model.replan() }
    }

    private var alarmKitAvailable: Bool {
        #if canImport(AlarmKit) && ENABLE_ALARMKIT
        if #available(iOS 26.1, *) { return true }
        #endif
        return false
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

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct BackupSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("backup.lastAt") private var lastBackup: Double = 0
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var pending: RestorePreview?
    @State private var errorText: String?
    @State private var confirmDelete = false
    @State private var exportURLs: [URL] = []

    var body: some View {
        List {
            DailyBackupSection()

            Section {
                Button {
                    Task {
                        do {
                            document = BackupDocument(data: try await model.backupData())
                            exporting = true
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                } label: {
                    SettingsLabel(title: "Back Up All Data", symbol: "square.and.arrow.down.fill", color: .blue)
                }
                if lastBackup > 0 {
                    LabeledContent("Last Backup", value: Date(timeIntervalSince1970: lastBackup).formatted(date: .abbreviated, time: .shortened))
                }
            } footer: {
                Text("Saves every byte Productium keeps to one file you choose where to keep: tasks, your time log, sleep and screen-time history, places, goals, what it has learned about you, About You, every prompt you've sent (with its screenshots) and every AI reply, AI usage, all settings, and a snapshot of notifications and permissions for debugging. Your API key isn't included: it stays in the Keychain.")
            }

            Section {
                Button { importing = true } label: {
                    SettingsLabel(title: "Restore from Backup…", symbol: "arrow.counterclockwise", color: .green)
                }
            } footer: {
                Text("Replaces everything on this phone with the backup. What's here now is set aside first, so nothing is lost by picking the wrong file.")
            }

            Section {
                if exportURLs.isEmpty {
                    Button { exportURLs = (try? model.exportFiles()) ?? [] } label: {
                        SettingsLabel(title: "Export Spreadsheets & Calendar", symbol: "tablecells.fill", color: .green)
                    }
                } else {
                    ShareLink(items: exportURLs) {
                        SettingsLabel(title: "Share \(exportURLs.count) Files", symbol: "square.and.arrow.up.fill", color: .blue)
                    }
                }
            } footer: {
                Text("CSV files for your own analysis, plus your plan as an .ics calendar.")
            }

            FeedbackSection()

            Section {
                Button("Delete All Data", role: .destructive) { confirmDelete = true }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Backup & Restore")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: model.backupFilename) { r in
            switch r {
            case .success:
                lastBackup = Date().timeIntervalSince1970
                model.toast = "Backup saved."
            case .failure(let e):
                errorText = e.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            switch r {
            case .success(let url):
                do { pending = try model.readBackup(from: url) } catch { errorText = (error as? ExportBundle.ReadError)?.description ?? error.localizedDescription }
            case .failure(let e):
                errorText = e.localizedDescription
            }
        }
        .alert("Restore This Backup?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { p in
            Button("Replace All Data", role: .destructive) { model.applyRestore(p) }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text((p.exportedAt.map { "Made \($0.formatted(date: .abbreviated, time: .shortened)). " } ?? "") + p.summary
                 + " Everything on this phone will be replaced.")
        }
        .alert("Couldn't Do That", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .confirmationDialog("Delete all Productium data on this phone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete All Data", role: .destructive) { model.deleteEverything() }
        } message: {
            Text("Back up first if you might want it again.")
        }
    }
}

/// Notes for whoever builds Productium. Kept in the app's data, so they travel in every backup and export.
struct FeedbackSection: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Section {
            TextField("What's working, what isn't, what you'd change…", text: $text, axis: .vertical)
                .lineLimit(3...8)
                .focused($focused)
            Button("Save Feedback") {
                model.addFeedback(text)
                text = ""
                focused = false
                model.toast = "Saved. It's in your next backup."
            }
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ForEach(model.state.feedback.suffix(3).reversed()) { f in FeedbackRow(feedback: f) }
            if !model.state.feedback.isEmpty {
                NavigationLink { AllFeedbackView() } label: {
                    LabeledContent("All Feedback", value: "\(model.state.feedback.count)")
                }
            }
        } header: { Text("Feedback") } footer: {
            Text("Goes into your backups and exports, nowhere else. Send the export file to share it.")
        }
    }
}

struct FeedbackRow: View {
    let feedback: Feedback

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(feedback.text).font(.subheadline).lineLimit(3)
            Text([feedback.appVersion, feedback.at.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Every note, newest first, by the version it was written in. Tap to edit, swipe to delete.
struct AllFeedbackView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Feedback?

    var body: some View {
        let notes = model.state.feedback.sorted { $0.at > $1.at }
        let versions = notes.reduce(into: [String]()) { out, f in
            let v = f.appVersion ?? "Unknown version"
            if !out.contains(v) { out.append(v) }
        }
        List {
            ForEach(versions, id: \.self) { v in
                Section(v) {
                    ForEach(notes.filter { ($0.appVersion ?? "Unknown version") == v }) { f in
                        Button { editing = f } label: { FeedbackRow(feedback: f) }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { model.deleteFeedback(f.id) }
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("All Feedback")
        .sheet(item: $editing) { f in FeedbackEditor(feedback: f) }
    }
}

struct FeedbackEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let feedback: Feedback
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Feedback", text: $text, axis: .vertical).lineLimit(3...12)
                } footer: {
                    Text([feedback.appVersion, feedback.at.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                }
                Section {
                    Button("Delete", role: .destructive) {
                        model.deleteFeedback(feedback.id)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Edit Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.updateFeedback(feedback.id, text: text)
                        dismiss()
                    }
                }
            }
            .onAppear { text = feedback.text }
        }
    }
}

/// v1.8: the keyed server copy is how data comes back after an uninstall; an export folder is optional.
struct DailyBackupSection: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false

    private var recovery: (text: String, ok: Bool) {
        switch Recovery.status(serverConnected: ClaudeClient.shared.serverConfigured, serverAt: ServerBackup.lastAt, now: Date()) {
        case .current(let at): return (at.formatted(date: .abbreviated, time: .shortened), true)
        case .stale(let at): return ("Last " + at.formatted(date: .abbreviated, time: .shortened), false)
        case .never: return ("Not Yet", false)
        case .notConnected: return ("Not Connected", false)
        }
    }

    var body: some View {
        let b = model.state.backup
        Section {
            LabeledContent {
                Text(recovery.text).foregroundStyle(recovery.ok ? Color.secondary : Theme.alert)
            } label: {
                SettingsLabel(title: "Server Recovery", symbol: recovery.ok ? "checkmark.icloud.fill" : "exclamationmark.icloud.fill",
                              color: recovery.ok ? .green : .orange)
            }
            if let e = ServerBackup.lastError {
                Label("Server copy: \(e)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.alert).font(.subheadline)
            }
            if let w = b.lastWrite {
                let size = model.lastBackupBytes.map { " · " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                LabeledContent("Last Copy on This Phone", value: w.formatted(date: .abbreviated, time: .shortened) + size)
            }
            if b.failing, let e = b.lastError {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.alert).font(.subheadline)
            }
            Button {
                Task {
                    await model.backupIfDue(force: true)
                    if let n = model.lastBackupBytes, model.state.backup.lastError == nil {
                        model.toast = "Backed up \(ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)) at \(Date().hm)"
                    }
                }
            } label: {
                if model.backingUp { Label("Backing Up…", systemImage: "arrow.triangle.2.circlepath") } else { Text("Back Up Now") }
            }
            .disabled(model.backingUp)
        } header: { Text("Twice a Day") } footer: {
            Text("A sealed copy goes to the Productium server, so a reinstall with the same API key can restore it.")
        }
        Section {
            Button { picking = true } label: {
                LabeledContent {
                    Text(BackupService.hasFolder ? (b.folderName ?? "Folder") : "None")
                } label: {
                    SettingsLabel(title: "Export Folder", symbol: "folder.fill", color: .blue)
                }
            }
            .foregroundStyle(.primary)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
                if case .success(let url) = r { model.chooseBackupFolder(url) }
            }
        } header: { Text("Optional") } footer: {
            Text(BackupService.hasFolder ? "Each backup is also saved as a file in this folder."
                 : "Backup files are kept in Files → On My iPhone → \(AppInfo.name) → Backups. Pick a folder to also keep them elsewhere.")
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
            do {
            Section {
                Text("Free signing lasts 7 days. SideStore re-signs it on your phone over Wi-Fi: open SideStore, connect LocalDevVPN, tap Refresh All.")
                Text("To make it automatic, add a daily Shortcuts automation with SideStore's “Refresh All Apps” action.")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            }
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
                Text("Full: a banner when you finish focus, a task or the day's plan, reach a new level or a streak week, and a bigger one for milestones and personal bests. Subtle: a light tap only. Off: nothing. Nothing is earned for just opening the app.")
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
