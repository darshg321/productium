import SwiftUI
import UniformTypeIdentifiers
import Charts
import ProductiumCore

struct ScreenTimeSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @AppStorage(LocalStore.Key.pauseOnOpen, store: LocalStore.defaults) private var pauseOnOpen = true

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
                ForEach(Recipe.screenTime) { r in NavigationLink { RecipeView(recipe: r) } label: { RecipeRow(recipe: r) } }
            } header: { Text("Automations") } footer: {
                if !Recipe.namesApps {
                    Text("Each kind of app gets two automations: one when its apps open, one when they close. For scrolling apps, the pause is the one that opens.\n\n\(Recipe.updateNote)")
                }
            }
            if Recipe.namesApps {
                HeardApps(phase: phase)
                Section {
                    Toggle("Pause Before Scrolling", isOn: $pauseOnOpen)
                } footer: {
                    Text("Opening one of your scrolling apps brings up a short pause first. “Go back anyway” skips it for \(Friction.graceMinutes) minutes.")
                }
            }
            let log = Friction.log
            Section {
                if !Recipe.namesApps {
                    ForEach(AppKind.allCases, id: \.self) { k in
                        LabeledContent(k.title, value: heard(k, log))
                    }
                }
                let triggers = model.automationsHeard
                ForEach(PhoneTrigger.allCases, id: \.self) { t in
                    LabeledContent(t.title, value: triggers[t.title].map { at in
                        (Date().timeIntervalSince(at) >= PhoneTriggers.silentAfter ? "⚠ " : "✓ ") + "\(at.relativeDay) \(at.hm)"
                    } ?? "Not set up")
                }
            } header: { Text(Recipe.namesApps ? "Other Automations" : "Working?") } footer: {
                if !Recipe.namesApps { Text("Open one of the apps for a few seconds, then come back: its kind shows when it opened and closed.") }
            }
            if let d = log.today(Date(), calendar: model.cal) {
                Section {
                    LabeledContent("Opened", value: "\(d.opens)×")
                    LabeledContent("Paused", value: "\(d.pauses)×")
                    if log.measuresClosing || !model.appMinutesToday().isEmpty {
                        let apps = model.appMinutesToday()
                        let scrolling = apps.filter { model.appKind($0.app) == CategoryTree.scrolling }.reduce(0) { $0 + $1.minutes }
                        LabeledContent("Scrolling", value: minutesLabel(scrolling))
                        LabeledContent("All apps", value: minutesLabel(apps.reduce(0) { $0 + $1.minutes }))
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
