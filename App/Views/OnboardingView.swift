import SwiftUI
import ProductiumCore
import UniformTypeIdentifiers

// v2.1 §10.2: four screens, one thing each: your week (a timetable photo), sleep, the group, then widgets and autopilot
// with the laptop's pairing code last. Goals are suggested after two weeks, activities keep their defaults, scrolling
// apps live in Settings → Screen Time and keeping a free-signed copy installed is a one-time card on Today.

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    /// An update with new setup steps: only what's new, then back to the app.
    var updating = false
    @State private var page: Page = .week
    @State private var serverKey = ClaudeClient.shared.apiKey ?? ""
    /// Asked on the first screen only if there was no key when it opened (so the field doesn't vanish mid-edit).
    @State private var needsKey = !ClaudeClient.shared.isConfigured
    @State private var permissionsDone = false
    @State private var workingPermissions = false
    @State private var studentType = "High school"
    @State private var hasTimetable = true
    @State private var showGroup = false
    @State private var showApps = false
    @State private var pairing: WhiteboardClient.Code?
    @State private var pairingError: String?
    /// A backup found in the folder remembered from before a reinstall.
    @State private var offer: RestorePreview?
    @State private var importing = false
    @State private var restoreError: String?

    enum Page: Int, CaseIterable {
        case week, sleep, group, finish
    }

    private var pages: [Page] { updating ? [.finish] : Page.allCases }

    var body: some View {
        VStack(spacing: 0) {
            if pages.count > 1 {
                HStack(spacing: 4) {
                    let current = pages.firstIndex(of: page) ?? 0
                    ForEach(Array(pages.enumerated()), id: \.element) { i, _ in
                        Capsule().fill(i <= current ? Color.accentColor : Color(.tertiarySystemFill)).frame(height: 4)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 12)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \((pages.firstIndex(of: page) ?? 0) + 1) of \(pages.count)")
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Color.clear.frame(height: 0).id("setuptop")
                        content
                        Color.clear.frame(height: 0).id("setupend")
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                // The test runner's `scroll setupend`: the bottom of a long screen (the laptop pairing code).
                .onChange(of: model.scrollTarget) { _, t in if t == "setupend" { proxy.scrollTo("setupend", anchor: .bottom) } }
                // Each screen starts at its top (Back from a scrolled screen would otherwise open the next one mid-way).
                .onChange(of: page) { _, _ in proxy.scrollTo("setuptop", anchor: .top) }
            }

            HStack {
                if page != pages.first {
                    Button("Back") { move(-1) }.buttonStyle(.bordered).controlSize(.large)
                }
                Spacer()
                if asksAutopilot {
                    // The last screen's one main action sits here (it was half under this bar in the scroll view,
                    // beside a second blue button); Skip finishes without it.
                    Button("Skip") { advance() }.buttonStyle(.bordered).controlSize(.large)
                    Button { Task { await askAll() } } label: {
                        Text(workingPermissions ? "Asking…" : "Turn On Autopilot")
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(workingPermissions)
                } else {
                    Button { advance() } label: {
                        Text(page == pages.last ? (updating ? "Back to Productium" : "Get Started") : page == .group && model.state.leaderboard.groups.isEmpty ? "Skip" : "Continue")
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(minWidth: 120)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }
            // The largest sizes would break "Get Started" across lines; the screen's text above still grows.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(20)
        }
        .background(Theme.background)
        .sheet(isPresented: $showApps) { ShortcutsGuideView(inSheet: true) }
        .sheet(isPresented: $showGroup) { GroupView().modifier(TestTextSize(size: model.testTextSize)) }
        .onAppear {
            if updating { page = .finish }
            if offer == nil && !updating {
                Task {
                    if let o = await model.backupToOffer() { offer = o }
                    if offer == nil, let o = await model.serverBackupToOffer() { offer = o }
                }
            }
        }
        .onChange(of: model.testSetupPage) { _, n in
            if let n, pages.indices.contains(n) { page = pages[n] }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            guard case .success(let url) = r else { return }
            Task {
                do { model.applyRestore(try await model.readBackup(from: url)) } catch {
                    restoreError = (error as? ExportBundle.ReadError)?.description ?? error.localizedDescription
                }
            }
        }
    }

    private func move(_ d: Int) {
        guard let i = pages.firstIndex(of: page), pages.indices.contains(i + d) else { return }
        withAnimation(.easeInOut(duration: 0.2)) { page = pages[i + d] }
    }

    /// The last screen before its permissions are asked: Turn On Autopilot is the main button, with Skip beside it.
    private var asksAutopilot: Bool { page == .finish && !permissionsDone }

    private func advance() {
        if page == pages.last, updating {
            model.finishSetup()
        } else if page == pages.last {
            model.seedGrid(skipping: [], schoolDefaults: studentType == "High school" && hasTimetable)
            model.state.onboarded = true
            model.finishSetup()
            model.save()
            Task { await model.refresh(force: true) }
        } else {
            move(1)
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .week: week
        case .sleep: sleep
        case .group: group
        case .finish: finish
        }
    }

    // MARK: 1. Your week

    private var week: some View {
        VStack(alignment: .leading, spacing: 18) {
            IconTile(symbol: "calendar.badge.clock", color: .blue, size: 56)
            Text("Your Week").font(.largeTitle.weight(.bold))
            Text("Send a photo of your timetable, or type your classes. Productium plans around them and learns the rest of your day as you go.")
                .lineSpacing(3)
            Picker("School type", selection: $studentType) {
                ForEach(["High school", "University", "Other"], id: \.self) { Text($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: studentType) { _, type in
                hasTimetable = type == "High school"
                model.state.prefs.sleepNeedMinutes = type == "High school" ? 540 : 480
                applySchoolDefaults()
            }
            Toggle("I Have a Timetable", isOn: $hasTimetable)
                .onChange(of: hasTimetable) { _, _ in applySchoolDefaults() }
            if needsKey {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Reading a photo or what you type goes through Claude on the Productium server. Add the key you were given (it starts with cs_).")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    field("Server key (starts with cs_)", text: $serverKey)
                    SaveAndTest(title: "Check Connection", service: "the server",
                                save: { ClaudeClient.shared.apiKey = serverKey.trimmingCharacters(in: .whitespaces) },
                                verify: { await ClaudeClient.shared.verify() })
                        .buttonStyle(.bordered)
                }
            }
            DumpBox()
            let known = model.state.entries.filter {
                $0.source == .you && $0.repeats != nil && $0.end != nil && $0.category != CategoryTree.sleep
            }.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
            if !known.isEmpty || !model.state.items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("So far").font(.subheadline.weight(.semibold))
                    ForEach(known) { entry in
                        if let repeatRule = entry.repeats, let end = entry.end {
                            Text("\(entry.title), \(repeatRule.days.text(model.cal)), \(entry.start.hm) to \(end.hm)")
                                .font(.subheadline)
                        }
                    }
                    ForEach(model.state.items.filter { $0.isOpen && $0.parentId == nil }) { i in
                        Text("\(i.title), due \(i.due.relativeDay)").font(.subheadline)
                    }
                }
                Text("Anything wrong? Write the correction in the box.").font(.footnote).foregroundStyle(.secondary)
            }
            restore
        }
    }

    @ViewBuilder private var restore: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Used Productium before?").font(.subheadline.weight(.semibold))
            if Persistence.setAside {
                Text("Your data from before 1.6 was kept aside. Restore a backup made with 1.6, or start fresh.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let o = offer {
                Button { model.applyRestore(o) } label: { Label(o.summary, systemImage: "clock.arrow.circlepath") }
                    .buttonStyle(.borderedProminent)
            }
            Button("Restore from a Backup File") { importing = true }.buttonStyle(.bordered)
            if let e = restoreError { Text(e).font(.footnote).foregroundStyle(Theme.alert) }
        }
        .padding(.top, 8)
    }

    private func applySchoolDefaults() {
        let highSchool = studentType == "High school" && hasTimetable
        model.state.prefs.schoolDays = highSchool ? [2, 3, 4, 5, 6] : []
        model.state.prefs.autoWake = highSchool
        model.state.prefs.assumeRoutines = highSchool
        model.state.prefs.prompts[.wake] = highSchool ? PromptSettings()[.wake] : .off
    }

    // MARK: 2. Sleep

    private var sleep: some View {
        @Bindable var m = model
        let now = Date()
        let monday = model.cal.nextDate(after: now, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime) ?? now
        let wake = Planner.wakePlan(for: monday, input: model.plannerInput(now: now))
        return VStack(alignment: .leading, spacing: 18) {
            IconTile(symbol: "bed.double.fill", color: Theme.sleep, size: 56)
            Text("Sleep").font(.largeTitle.weight(.bold))
            Text("Teens need 8 to 10 hours. Your bedtime is worked back from when you have to be up, which comes from your first class and how long it takes you to get there. Nights on target count in the game.")
                .lineSpacing(3)
            Stepper(value: $m.state.prefs.sleepNeedMinutes, in: 420...600, step: 15) {
                Text("About \(minutesLabel(model.state.prefs.sleepNeedMinutes)) a night").font(.headline)
            }
            Text("For next Monday: up at \(wake.wake.hm) and in bed by \(wake.wake.addingTimeInterval(-Double(model.state.prefs.sleepNeedMinutes) * 60).hm).")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 3. The group

    private var group: some View {
        VStack(alignment: .leading, spacing: 18) {
            IconTile(symbol: "person.2.fill", color: .purple, size: 56)
            Text("Your Group").font(.largeTitle.weight(.bold))
            Text("Study with friends: see who's studying now and join in, keep a streak together, and share a weekly quest.")
                .lineSpacing(3)
            if !model.state.leaderboard.groups.isEmpty {
                Label("You're in a group.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if needsKey && !ClaudeClient.shared.isConfigured {
                Text("A group goes through the Productium server, so it needs the key from the first step.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Button(model.pendingInvite == nil ? "Start or Join a Group" : "Join Your Invite") { showGroup = true }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            Text("Optional. You can do this any time with the people button on Today.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: 4. Widgets and autopilot

    private var finish: some View {
        VStack(alignment: .leading, spacing: 18) {
            IconTile(symbol: "wand.and.sparkles", color: .orange, size: 56)
            Text("Widgets and Autopilot").font(.largeTitle.weight(.bold))
            Text("Productium tracks your day by itself and asks you to confirm in one go in the evening. Each of these lets it see a bit more.")
                .lineSpacing(3)
            VStack(alignment: .leading, spacing: 12) {
                reason("Notifications", "Confirm drafts and answer the quick check from the Lock Screen.", "bell.badge.fill", .red)
                reason("Health", "Sleep, wake-up time and workouts, so a short night means a lighter day.", "heart.fill", .pink)
                reason("Calendar", "So it never plans over things already in there.", "calendar", .red)
                reason("Location", "Notices when you leave home and get to school. Choose “Always”.", "location.fill", .blue)
                reason("Alarms", "Sets your wake-up alarm for you.", "alarm.fill", .orange)
            }
            if permissionsDone {
                Label("Autopilot is on.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }

            Text("Widgets").font(.headline).padding(.top, 8)
            VStack(alignment: .leading, spacing: 8) {
                step(1, "Touch and hold the Home Screen, then tap Edit → Add Widget.")
                step(2, "Find Productium: Streak, Today and Mood. The Lock Screen takes them too.")
            }

            Text("Your Phone's Apps").font(.headline).padding(.top, 8)
            Text(Recipe.namesApps ? "Two shortcuts, once, and every app you use is counted by name." : "Shortcuts automations count the time in your apps.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Set Up App Counting") { showApps = true }.buttonStyle(.bordered)

            Text("Your Laptop").font(.headline).padding(.top, 8)
            Text("Open \(ClaudeClient.defaultURL.host() ?? "productium.darsh.app") on it and type this code. That's your Board; Track This Laptop there is one line to paste, and the laptop's time fills in your day.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let pairing {
                Text(pairing.code).font(.title.monospaced()).textSelection(.enabled)
                Text("One use · expires after \(pairing.expiresIn / 60) minutes").font(.footnote).foregroundStyle(.secondary)
            } else if WhiteboardClient() != nil {
                Button("Get Pairing Code") { Task { await pair() } }.buttonStyle(.bordered)
            } else {
                Text("Needs the server key; get a code later from Board → Use on Another Device.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let pairingError { Text(pairingError).font(.footnote).foregroundStyle(Theme.alert) }
            Text("All optional. Turn any of it on later in Settings → Connections.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func pair() async {
        guard let client = WhiteboardClient() else { return }
        do { pairing = try await client.pair(); pairingError = nil }
        catch { pairingError = "Couldn't get a pairing code." }
    }

    // MARK: Pieces

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        SecureField(prompt, text: text)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func reason(_ title: String, _ why: String, _ symbol: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(why).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Color.accentColor).frame(width: 16)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func askAll() async {
        workingPermissions = true
        model.state.integrations.notifications = await NotificationService.requestAuthorization()
        var healthAnswered = false
        do { try await HealthService.shared.requestAuthorization(); healthAnswered = true } catch {}
        model.state.integrations.health = HealthService.shared.available && healthAnswered
        model.observeSleepIfOn()
        model.state.integrations.healthNeedsRequest = await HealthService.shared.requestNeeded()
        model.state.integrations.calendarImport = await CalendarService.shared.requestAccess()
        model.state.integrations.alarms = await AlarmService.requestAuthorization()
        LocationService.shared.requestAlways()
        var waited = 0
        while LocationService.shared.status == .notDetermined, waited < 120 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            waited += 1
        }
        if let loc = await LocationService.shared.currentLocation() {
            model.state.places.removeAll { $0.id == "home" }
            model.state.places.append(SavedPlace(id: "home", name: "Home", latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude))
            LocationService.shared.monitor(model.state.places)
            model.state.integrations.location = true
        }
        model.save()
        workingPermissions = false
        permissionsDone = true
    }
}

/// v2.1 §10.2: what was the onboarding's "Keep It Installed" step, once on Today for a free-signed copy.
struct KeepInstalledCard: View {
    @Environment(AppModel.self) private var model
    @AppStorage(LocalStore.Key.keepInstalledSeen, store: LocalStore.defaults) private var seen = false

    var body: some View {
        if !seen, let expiry = model.signatureExpiry {
            // One row, not four steps on Today: the guide is in Settings → Keeping It Installed.
            Card(padding: 14) {
                HStack(spacing: 12) {
                    NavigationLink { InstallSettings() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.clockwise").foregroundStyle(.indigo)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Keep It Installed").font(.subheadline.weight(.semibold))
                                Text("Works until \(expiry.formatted(.dateTime.month().day()))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { withAnimation { seen = true } } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .accessibilityLabel("Hide")
                }
            }
        }
    }
}
