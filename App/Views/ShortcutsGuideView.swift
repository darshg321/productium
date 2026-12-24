import SwiftUI
import AppIntents
import ProductiumCore

struct ShortcutsGuideView: View {
    @Environment(\.dismiss) private var dismiss
    var inSheet = false

    var body: some View {
        if inSheet {
            NavigationStack {
                list.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
        } else {
            list
        }
    }

    private var list: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Shortcuts can run a Productium action the moment something happens on your phone: an app opens, you get home, you tap your phone on a sticker on your desk.")
                    Text(Recipe.inShortcuts ? "Every recipe here is a shortcut with an automation at its top, set to run without asking."
                         : "Every recipe here is an automation in the Shortcuts app set to **Run Immediately**, so it never asks first.")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .padding(.vertical, 4)
                Button { openShortcuts() } label: { Label("Open Shortcuts", systemImage: "arrow.up.forward.app") }
            }

            Section {
                ForEach(Array(Recipe.essentials.enumerated()), id: \.element.id) { i, r in
                    NavigationLink { RecipeView(recipe: r) } label: {
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Color.accentColor)
                            RecipeRow(recipe: r)
                        }
                    }
                }
            } header: { Text("Start Here") } footer: {
                Text(Recipe.namesApps ? "The one to set up: it counts every app by name and fills in your day. Everything below is optional."
                     : "Set these up in order. Each kind of app needs one automation when it opens and one when it closes, so Productium can count its time and fill in your day. Everything below is optional.\n\n\(Recipe.updateNote)")
            }

            Section {
                ForEach(Recipe.screenTime.filter { r in !Recipe.essentials.contains { $0.id == r.id } }) { r in
                    NavigationLink { RecipeView(recipe: r) } label: { RecipeRow(recipe: r) }
                }
            } header: { Text("More for Scrolling") } footer: {
                if !Recipe.namesApps { Text("Opening an app of another kind ends the last one, so the more kinds you set up, the more exact the counting.") }
            }

            Section("Starting Work") {
                ForEach(Recipe.starting) { r in NavigationLink { RecipeView(recipe: r) } label: { RecipeRow(recipe: r) } }
            }

            Section {
                ForEach(Recipe.routine) { r in NavigationLink { RecipeView(recipe: r) } label: { RecipeRow(recipe: r) } }
            } header: { Text("Checking In Without Tapping") } footer: {
                Text("Each check-in teaches Productium how long your mornings and commute really take.")
            }

            Section {
                ForEach(Recipe.quick) { r in NavigationLink { RecipeView(recipe: r) } label: { RecipeRow(recipe: r) } }
                ShortcutsLink()
                    .shortcutsLinkStyle(.automaticOutline)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            } header: { Text("Quick Input") } footer: {
                Text("Siri already knows these, no setup: “Tell Productium bio quiz Thursday”, “Productium left home”, “Start focus in Productium”, “What's the plan in Productium”.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Shortcuts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func openShortcuts() {
    if let u = URL(string: "shortcuts://") { UIApplication.shared.open(u) }
}

struct RecipeRow: View {
    let recipe: Recipe
    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: recipe.symbol, color: recipe.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(recipe.title)
                Text(recipe.trigger).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct RecipeView: View {
    @Environment(\.scenePhase) private var phase
    let recipe: Recipe
    @State private var copied: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    IconTile(symbol: recipe.symbol, color: recipe.color, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.title).font(.title3.weight(.bold))
                        Text(recipe.trigger).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                Text(recipe.why).font(.subheadline)
            }
            ForEach(recipe.parts, id: \.title) { part in
                Section {
                    ForEach(Array(part.steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("\(i + 1)").font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(Color.accentColor).frame(width: 18)
                            Text(LocalizedStringKey(step)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } header: {
                    Text(part.title)
                } footer: {
                    if let n = part.note { Text(n) }
                }
            }
            if recipe.id == "every" { HeardApps(phase: phase) }
            if !recipe.copy.isEmpty {
                Section("Copy") {
                    ForEach(recipe.copy, id: \.self) { text in
                        Button {
                            UIPasteboard.general.string = text
                            copied = text
                        } label: {
                            LabeledContent {
                                Image(systemName: copied == text ? "checkmark" : "doc.on.doc")
                            } label: {
                                Text(text).font(.subheadline.monospaced()).foregroundStyle(.primary)
                            }
                        }
                    }
                }
            }
            Section {
                Button { openShortcuts() } label: { Label("Open Shortcuts", systemImage: "arrow.up.forward.app") }
            } footer: {
                if let t = recipe.tip { Text(t) }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(recipe.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Whether the pair for every app is working: the last app each one named. Read again each time you come back.
struct HeardApps: View {
    let phase: ScenePhase

    var body: some View {
        let last = Friction.log.lastNamed
        Section {
            row("Opened", last.opened.map { ($0.app, $0.openedAt) })
            row("Closed", last.closed.flatMap { s in s.endedAt.map { (s.app, $0) } })
        } header: { Text("Working?") } footer: {
            Text("Open one of the apps for a few seconds, then come back here.")
        }
    }

    private func row(_ title: String, _ last: (app: String, at: Date)?) -> some View {
        LabeledContent {
            Text(last.map { "\($0.app), \($0.at.relativeDay) \($0.at.hm)" } ?? "Not yet")
        } label: {
            Label(title, systemImage: last == nil ? "circle.dashed" : "checkmark.circle.fill")
                .foregroundStyle(last == nil ? Color.secondary : Color.green)
        }
    }
}

struct Recipe: Identifiable {
    struct Part { var title: String; var steps: [String]; var note: String? = nil }
    var id: String
    var title: String
    var trigger: String
    var symbol: String
    var color: Color
    var why: String
    var parts: [Part]
    var copy: [String] = []
    var tip: String? = nil

    /// iOS 27 has no Automation tab: a shortcut holds its own automation, as the first thing in it.
    static var inShortcuts: Bool { if #available(iOS 27.0, *) { return true } else { return false } }
    /// iOS 27.2's App automation names the app both when it opens and when it closes, so one pair covers every app.
    static var namesApps: Bool { if #available(iOS 27.2, *) { return true } else { return false } }
    static let updateNote = "On iOS 27.2 or later, two shortcuts cover every app instead. Worth updating first: Settings → General → Software Update."

    static func start(_ trigger: String) -> [String] {
        [inShortcuts ? "In Shortcuts, tap **+**. If it asks what the shortcut should do, tap **Edit**. Then tap **Automation** in the list of actions."
            : "In Shortcuts, open the **Automation** tab and tap **+** (top right). If you have no automations yet, tap **New Automation**.",
         trigger]
    }
    static let runNow = inShortcuts ? "Tap the arrow on the trigger you just added. Leave **Automation** on, and turn **Confirm Before Run** and **Notify** off."
        : "Choose **Run Immediately**, turn **Notify When Run** off, and tap **Next**."
    static let blank = inShortcuts ? "Tap the search bar at the bottom, for the action."
        : "Tap **Create New Shortcut** (some versions call it **New Blank Automation**), then **Add Action**."

    /// The ones to set up first, in order.
    static var essentials: [Recipe] {
        namesApps ? [everyApp] : ["pause", "count", "messaging", "stop"].compactMap { id in scrolling.first { $0.id == id } }
    }

    /// Settings → Screen Time: the pair for every app, or before iOS 27.2 one pair per kind.
    static var screenTime: [Recipe] {
        namesApps ? [everyApp] + scrolling.filter { ["gray", "grayapps"].contains($0.id) } : scrolling
    }

    static let everyApp = Recipe(
        id: "every", title: "Count Every App", trigger: "Two shortcuts, once",
        symbol: "hourglass", color: .purple,
        why: "One shortcut runs when any of your apps opens, the other when it closes. iOS tells Productium which app it was, so each one is counted by name and your day fills in.",
        parts: [
            Part(title: "1. When an app opens", steps: start("Tap **App**. Tap the app in the trigger and tick every app you want counted. Leave it on **Is Opened**.") + [
                runNow,
                "Tap the search bar at the bottom, search for **App Opened** (Productium) and tap it.",
                "In the action, tap **App**, then **Select Variable**, and pick **App** from the trigger at the top. Go back to save.",
            ]),
            Part(title: "2. When it closes", steps: [
                "Touch and hold the shortcut you just made and tap **Duplicate**, then edit the copy. Your apps are already ticked.",
                "Change the trigger to **Is Closed** only, and check its **Automation** is on.",
                "Remove **App Opened**, add **App Closed** (Productium), and set its **App** the same way.",
            ], note: "You can share both with a friend: in iOS 27 the automation travels with the shortcut, and they only turn it on."),
        ])

    /// One "is opened" and one "is closed" automation for a kind of app (Shortcut Input never passes the
    /// app's name, so time is counted per kind).
    static func kindParts(_ kind: String, apps: String) -> [Part] {
        [Part(title: "When they open", steps: start("Scroll down to **App** and tap it.") + [
            "Tap **Choose**, tick \(apps), then tap **Done**.",
            "Leave **Is Opened** ticked and untick **Is Closed**.",
            runNow, blank,
            "Search for **App Opened** (Productium) and tap it. Tap the blue **Kind** and pick **\(kind)**. Tap **Done**.",
         ]),
         closePart(kind),
         Part(title: "Check it works", steps: [
            "Open one of those apps for a few seconds, then come back to Productium.",
            "**Settings → Screen Time** shows when \(kind) last opened and closed.",
         ])]
    }

    static func closePart(_ kind: String) -> Part {
        Part(title: "When they close", steps: start("Scroll down to **App** and tap it.") + [
            "Tap **Choose** and tick the same apps. Tap **Done**.",
            "Untick **Is Opened** and tick **Is Closed**.",
            runNow, blank,
            "Search for **App Closed** (Productium) and tap it. Tap the blue **Kind** and pick **\(kind)**. Tap **Done**.",
        ], note: "To see each app on its own, make one pair per app and type its name in **App**.")
    }

    static let scrolling: [Recipe] = [
        Recipe(id: "pause", title: "Pause Before Scrolling", trigger: "When Instagram, TikTok… is opened",
               symbol: "hand.raised.fill", color: .purple,
               why: "Opening one of those apps brings up a short pause in Productium with something better to do. Tap “Go back anyway” and there's no pause for 10 minutes. In a study, a pause like this cut how often people opened those apps by more than half.",
               parts: [
                Part(title: "iOS 26 and later: one action", steps: start("Scroll down and tap **App**.") + [
                    "Tap **Choose**, tick every app you lose time in (you can pick several), then tap **Done**.",
                    "Leave **Is Opened** ticked and untick **Is Closed**.",
                    runNow, blank,
                    "Search for **Pause Before Scrolling** (under Productium), set **Kind: Scrolling**, then tap **Done**.",
                ], note: "The action brings Productium forward only when a pause is due, and stays out of the way during the 10 minutes after “Go back anyway”. If iOS asks whether Productium may open, allow it once."),
                Part(title: "iOS 17 and 18: three actions", steps: [
                    "Make the same automation as above, up to tapping **Create New Shortcut** (skip adding Pause Before Scrolling).",
                    "Add **Should I pause?** (Productium).",
                    "Add **If**. Set it to **If Result is true**.",
                    "Inside the If, add **Open URLs** and type \(AppInfo.scheme)://gap as the URL.",
                    "Delete the empty **Otherwise** part if you like, then tap **Done**.",
                ]),
               ],
               copy: ["\(AppInfo.scheme)://gap"],
               tip: "The pause also starts counting their time as Scrolling. Add Count Scrolling Time so Productium knows when you leave."),
        Recipe(id: "count", title: "Count Scrolling Time", trigger: "When your scrolling apps close",
               symbol: "timer", color: .indigo,
               why: "Tells Productium when you leave your scrolling apps, so it counts your minutes each day. iOS's “Is Closed” can miss going Home or locking the phone, so a session with no clear end counts as your usual length (marked estimated), never the whole evening.",
               parts: [
                closePart("Scrolling"),
                Part(title: "No pause?", steps: [
                    "If you don't want the pause, make the “is opened” automation with **App Opened** (Kind: **Scrolling**) instead of Pause Before Scrolling.",
                ]),
               ]),
        Recipe(id: "messaging", title: "Messaging Time", trigger: "When Messages, Discord… open and close",
               symbol: "message.fill", color: .teal,
               why: "Counts the time you spend messaging and files it under Messaging, as assumed time you can confirm. Opening a messaging app also ends a scrolling session, so it's never longer than it was.",
               parts: kindParts("Messaging", apps: "your messaging apps (Messages, Discord, WhatsApp, Snapchat…)")),
        Recipe(id: "kinds", title: "Video, Games and Other Apps", trigger: "Optional: the same pair for each kind",
               symbol: "apps.iphone", color: .orange,
               why: "Video and Games count as Scrolling, each in its own place. Other Apps (Safari, Notes, Camera…) only count as screen time, but opening one ends whatever was open before.",
               parts: kindParts("Video, Games or Other Apps", apps: "the apps of that kind")),
        Recipe(id: "stop", title: "Stop Counting at Night", trigger: "Charger connected, alarm stopped, a Focus turns on",
               symbol: "powerplug.fill", color: .mint,
               why: "Plugging in, stopping your alarm, or turning on a Sleep, Work or Driving Focus almost always means you're done scrolling. Productium ends any open session then, and cancels the “still scrolling?” check-ins that would otherwise keep firing on a locked phone.",
               parts: [
                Part(title: "Make one for each", steps: start("Choose **Charger** → **Is Connected**, or **Alarm** → **Is Stopped**, or **Sleep**, **Work** or **Driving** (Focus) → **Turns On**.") + [
                    runNow, blank,
                    "Search for **Probably Stopped Scrolling** (Productium), tap it, and pick what happened: **Charger connected**, **Alarm stopped** or **A Focus turned on**. Tap **Done**.",
                ], note: "Opening Productium, or running any of its actions, also ends a session."),
               ],
               tip: "When you answer “No, I stopped” to a check-in, the session ends at the later of your last “yes” and your usual session length. No answer ends it the same way."),
        Recipe(id: "gray", title: "Grayscale at Night", trigger: "Add to your pause automation",
               symbol: "circle.lefthalf.filled", color: .gray,
               why: "A gray screen is less rewarding to scroll. This turns it on only when the plan says wind-down or sleep, so it never gets in the way during the day.",
               parts: [
                Part(title: "Once", steps: [
                    "In **Settings**, go to **Accessibility** → **Display & Text Size** → **Color Filters**, choose **Grayscale**, then turn Color Filters back off. Shortcuts uses whichever filter is picked here.",
                ]),
                Part(title: "In the pause automation", steps: [
                    "Open your **Pause Before Scrolling** automation and tap the shortcut to edit it.",
                    "At the top, add **Is It Screens-Off Time?** (Productium).",
                    "Add **If**, set to **If Result is true**.",
                    "Inside the If, add **Set Color Filters** and leave it on **Turn On**.",
                    "In **Otherwise**, add **Set Color Filters** and tap **Turn** to switch it to **Turn Off**.",
                    "Tap **Done**.",
                ]),
               ]),
        Recipe(id: "grayapps", title: "Grayscale While You Scroll", trigger: "When those apps are opened and closed",
               symbol: "circle.lefthalf.filled.inverse", color: .gray,
               why: "In trials, turning the screen gray cut daily screen time (a 2023 randomised field experiment, about 110 people, found a drop right away that outlasted time limits). It's the reverse of the pause: the apps stay, they just feel less rewarding. This turns gray on while one of those apps is open and back off when you leave.",
               parts: [
                Part(title: "Once", steps: [
                    "In **Settings**, go to **Accessibility** → **Display & Text Size** → **Color Filters**, choose **Grayscale**, then turn Color Filters back off.",
                ]),
                Part(title: "When the apps open", steps: start("Tap **App**.") + [
                    "Tap **Choose**, tick the apps you lose time in, then **Done**. Leave **Is Opened** ticked and untick **Is Closed**.",
                    runNow, blank,
                    "Add **Set Color Filters** and leave it on **Turn On**. Tap **Done**.",
                ]),
                Part(title: "When the apps close", steps: start("Tap **App**.") + [
                    "Choose the same apps. Untick **Is Opened** and tick **Is Closed**.",
                    runNow, blank,
                    "Add **Set Color Filters** and tap **Turn** to switch it to **Turn Off**. Tap **Done**.",
                ], note: "“Is Closed” can miss going Home, so the screen may stay gray until you open and leave an app again. Triple-click the side button can turn Color Filters off at any time if you add it under Accessibility Shortcut."),
               ]),
    ]

    static let starting: [Recipe] = [
        Recipe(id: "nfc", title: "Tap Your Desk to Start", trigger: "When an NFC tag is scanned",
               symbol: "wave.3.right", color: .blue,
               why: "Stick a cheap NFC sticker where you work. Touching the top of your phone to it starts the block that's on now, or the next one. Starting is the hard part; this makes it one movement.",
               parts: [
                Part(title: "Steps", steps: start("Tap **NFC**, then **Scan**, and hold the top of your iPhone to the sticker. Name it (e.g. Desk).") + [
                    runNow, blank,
                    "Search for **Start focus** (Productium), tap it, then **Done**.",
                ], note: "Any blank NTAG215 or NTAG213 sticker works."),
               ]),
        Recipe(id: "focus", title: "Start with a Focus", trigger: "When a Focus turns on",
               symbol: "moon.circle.fill", color: .indigo,
               why: "If you already turn on a Study or Work Focus, let it start Productium's focus session at the same time.",
               parts: [
                Part(title: "Steps", steps: start("Tap **Focus**, choose your Study or Work Focus, and pick **When Turning On**.") + [
                    runNow, blank,
                    "Add **Start focus** (Productium), then **Done**.",
                ]),
               ]),
        Recipe(id: "notify", title: "Let Reminders Through Focus", trigger: "Settings, once",
               symbol: "bell.badge.fill", color: .red,
               why: "Block starts, leave-by warnings and bedtime can be silenced by a Focus, so allow Productium in the Focuses you use.",
               parts: [
                Part(title: "For each Focus you use", steps: [
                    "Open **Settings** → **Focus** and tap the Focus (e.g. Sleep, Personal).",
                    "Under **Allow Notifications**, tap **Apps** → **Add**, pick **Productium**, then **Done**.",
                    "Sleep Focus: allow it there too, or bedtime reminders wait until morning.",
                ]),
               ]),
    ]

    static let routine: [Recipe] = [
        Recipe(id: "wifi", title: "Arriving by Wi-Fi", trigger: "When your home or school Wi-Fi joins",
               symbol: "wifi", color: .blue,
               why: "Joining the network ends the trip there, so the commute is logged to the minute without Location.",
               parts: [
                Part(title: "Home", steps: start("Tap **Wi-Fi**, then **Choose** and pick your home network. Choose **Joins** (When Joining).") + [
                    runNow, blank,
                    "Add **Phone Trigger** (Productium) and set **What happened** to **Home Wi-Fi Joined**. Tap **Done**.",
                ]),
                Part(title: "School", steps: [
                    "Make another Wi-Fi automation for the school network, and choose **School Wi-Fi Joined**.",
                ]),
               ]),
        Recipe(id: "wake", title: "Log When You Wake Up", trigger: "When your alarm stops",
               symbol: "alarm.fill", color: .orange,
               why: "Your real wake-up time makes tomorrow's alarm and morning plan more accurate.",
               parts: [
                Part(title: "Steps", steps: start("Tap **Alarm**, choose **Is Stopped**, and pick **Wake-Up** (or Any).") + [
                    runNow, blank,
                    "Add **Alarm Stopped** (Productium). Tap **Done**.",
                ], note: "Uses the Clock app's alarms. If you use Productium's wake-up alarm instead, use **Sleep** → **Waking Up** as the trigger."),
               ]),
        Recipe(id: "bed", title: "Going to Bed", trigger: "When you plug in at night, or Sleep Focus turns on",
               symbol: "bed.double.fill", color: .indigo,
               why: "Plugging in at night or Sleep Focus starting is a good sign you're done for the day: Sleep starts by itself. In the afternoon the charger does nothing.",
               parts: [
                Part(title: "Charger", steps: start("Tap **Charger** and choose **Is Connected**.") + [
                    runNow, blank,
                    "Add **Phone Trigger** (Productium) with **Charger Connected**. Tap **Done**.",
                ]),
                Part(title: "Sleep Focus", steps: start("Tap **Sleep**, then **Bedtime Begins**, or **Focus** → **Sleep** → **When Turning On**.") + [
                    runNow, blank,
                    "Add **Phone Trigger** with **Sleep Focus On**. Tap **Done**.",
                ]),
               ]),
    ]

    static let quick: [Recipe] = [
        Recipe(id: "action", title: "Action Button or Back Tap", trigger: "Press or tap to tell Productium",
               symbol: "hand.tap.fill", color: .orange,
               why: "Say anything (“bio quiz Thursday”, “skipped practice”) without opening the app.",
               parts: [
                Part(title: "Action button (iPhone 15 Pro and later)", steps: [
                    "**Settings** → **Action Button**, swipe to **Shortcut**, tap **Choose a Shortcut**.",
                    "Pick **Tell Productium**.",
                ], note: "If it isn't in the list, make a shortcut first: in Shortcuts tap **+**, add **Tell Productium**, and save it. Then pick that shortcut."),
                Part(title: "Back Tap (any iPhone 8 or later)", steps: [
                    "**Settings** → **Accessibility** → **Touch** → **Back Tap** → **Double Tap**.",
                    "Scroll to Shortcuts and pick **Tell Productium**.",
                ], note: "Back Tap lists the shortcuts in your library, so you may need to make the one-action shortcut above first."),
               ]),
    ]
}
