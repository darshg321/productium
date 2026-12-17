import SwiftUI
import UIKit
import ProductiumCore

/// Dev builds only (checked at run time): a test runner (Claude Code, the CI simulator, `scripts/test/device.sh`) drives the app through a
/// file. It writes `Documents/test/commands.txt`; the app picks it up within a second, runs it line by line, and writes
/// `Documents/test/results.txt` (ending in `DONE`), screenshots to `shots/` and state dumps to `dumps/`.
/// Commands (one per line, `#` comments):
///   scenario <fresh|today|history|evening|alerts|leaderboard>   reset   tab <today|schedule|tasks|review|group|settings>
///   open <productium://…>   say <text>   start <title>   start-next   stop   mood <1-5>   confirm-today   approve   decline
///   answer <yes|no|skipped|sick|no-school>   dismiss   scroll <card>   review   now <action>   backup
///   refresh   replan   learn   leaderboard   server [http://127.0.0.1:PORT]   board [seconds]   wait <seconds>
///   shot <name>   dump <name>
@MainActor
final class TestHooks {
    /// The `.id`s `scroll` can reach: Today's (today_view) and Review's cards.
    static let cards: Set<String> = ["top", "upnext", "grid", "gaps", "box", "tomorrow", "week", "where", "mood", "note", "progress", "time", "group", "setupend"]

    static let shared = TestHooks()
    private var started = false
    private var running = false

    static var dir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("test", isDirectory: true)
    }
    private var inbox: URL { Self.dir.appendingPathComponent("commands.txt") }
    private var results: URL { Self.dir.appendingPathComponent("results.txt") }

    func start(_ model: AppModel) {
        guard AppInfo.isDev, !started else { return }
        started = true
        for sub in ["shots", "dumps"] {
            try? FileManager.default.createDirectory(at: Self.dir.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        Task { @MainActor in
            while true {
                if !running, FileManager.default.fileExists(atPath: inbox.path) { await runInbox(model) }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
    }

    private func runInbox(_ model: AppModel) async {
        running = true
        // A run takes minutes: keep the screen on so Auto-Lock doesn't suspend the app halfway through.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { running = false; UIApplication.shared.isIdleTimerDisabled = false }
        guard let text = try? String(contentsOf: inbox, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: inbox)
        var out: [String] = []
        var errors = 0
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        model.log(.lifecycle, "test_run", ["commands": "\(lines.count)"])
        for line in lines {
            let r = await run(line, model)
            if r.hasPrefix("error") { errors += 1 }
            out.append("\(r.hasPrefix("error") ? "ERR" : "ok ") \(line)\(r == "ok" ? "" : " → " + r)")
            try? (out.joined(separator: "\n") + "\n").write(to: results, atomically: true, encoding: .utf8)
        }
        out.append("DONE \(lines.count - errors) ok, \(errors) errors")
        try? (out.joined(separator: "\n") + "\n").write(to: results, atomically: true, encoding: .utf8)
    }

    private func run(_ line: String, _ m: AppModel) async -> String {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let cmd = parts[0].lowercased(), arg = parts.count > 1 ? parts[1] : ""
        switch cmd {
        case "scenario":
            guard let s = Scenario(rawValue: arg) else { return "error: scenarios are " + Scenario.allCases.map(\.rawValue).joined(separator: ", ") }
            dismissSheets()
            m.loadScenario(Scenarios.make(s, now: Date(), calendar: m.cal))
            m.finishSetup()
            await settle(1.2)
            return "ok"
        case "setup":
            // v2.1 §10.2: onboarding's screens, by number from 0, after `reset`.
            guard let n = Int(arg) else { return "error: setup N" }
            m.testSetupPage = n
            await settle(0.6)
            return "ok"
        case "reset":
            dismissSheets()
            m.loadScenario(AppState())
            await settle(1)
            return "ok"
        case "tab":
            let tabs = ["today", "schedule", "board", "tasks", "review", "group", "settings"]
            guard tabs.contains(arg) else { return "error: tabs are " + tabs.joined(separator: ", ") }
            dismissSheets()
            m.deepLink = "productium://\(arg)"
            await settle(0.8)
            return "ok"
        case "open":
            guard let url = URL(string: arg) else { return "error: not a URL" }
            m.deepLink = AppInfo.normalised(url)
            await settle(1.2)
            return "ok"
        case "say":
            guard !arg.isEmpty else { return "error: say what?" }
            let ok = await m.submit(arg, source: .app)
            await settle(0.8)
            return ok ? "ok: " + (m.state.conversation.turns.last?.reply ?? "") : "error: not sent (queued in the outbox)"
        case "start":
            m.start(title: arg, source: "test")
            await settle(0.8)
            return m.running.map { "ok: running \($0.title)" } ?? "error: nothing running"
        case "start-next":
            m.startNowOrNext()
            await settle(0.8)
            return m.running.map { "ok: running \($0.title)" } ?? "error: nothing started"
        case "stop":
            m.stopRunning(source: "test")
            await settle(0.8)
            return "ok"
        case "mood":
            guard let n = Int(arg), (1...5).contains(n) else { return "error: mood 1-5" }
            m.logMood(n, energy: nil, note: nil)
            return "ok"
        case "confirm-today":
            let today = Days.dayInterval(Date(), m.cal)
            m.confirmAll(in: DateInterval(start: today.start, end: Date()))
            await settle(0.8)
            return "ok: " + (m.toast ?? "")
        case "approve", "decline":
            guard let a = m.approvals.first else { return "error: nothing waiting" }
            if cmd == "approve" { m.approve(a.id) } else { m.decline(a.id) }
            await settle(0.8)
            return "ok"
        case "answer":
            guard let q = m.state.inference.pending.first else { return "error: no question" }
            let map: [String: NotificationAction] = ["yes": .questionYes, "skipped": .questionSkipped, "sick": .questionSick,
                                                     "no-school": .questionNoSchool]
            guard let action = map[arg.isEmpty ? "yes" : arg] else { return "error: answers are " + map.keys.sorted().joined(separator: ", ") }
            m.answerQuestion(action, id: "track.qyes.\(q.id)", text: "")
            await settle(0.8)
            return "ok"
        case "dismiss":
            dismissSheets()
            await settle(0.6)
            return "ok"
        case "scroll":
            // An id no card has would scroll nowhere and still pass; the run fails instead.
            guard Self.cards.contains(arg) else { return "error: no card \(arg) (cards: \(Self.cards.sorted().joined(separator: ", ")))" }
            m.scrollTarget = arg
            await settle(0.9)
            m.scrollTarget = nil
            return "ok"
        case "review":
            dismissSheets()
            m.deepLink = "productium://review"
            await settle(0.8)
            return "ok"
        case "now":
            // A Now Live Activity button, as the Lock Screen would press it (stop, start:<title>, yes:<ref>, …).
            m.nowAction(arg)
            await settle(0.8)
            return "ok: " + (m.nowState().map { "\($0.card.kind.rawValue) \($0.card.title)" } ?? "nothing")
        case "backup":
            await m.backupIfDue(force: true)
            return m.state.backup.failing ? "error: \(m.state.backup.lastError ?? "")" : "ok: \(m.state.backup.lastFile ?? "no folder")"
        case "refresh":
            await m.refresh(full: false, force: true)
            return "ok"
        case "replan":
            m.replan()
            return "ok"
        case "learn":
            m.learnAdherence()
            return "ok: adherence \(Int(m.state.learned.adherence * 100))%, good hours \(m.state.learned.goodHours())"
        case "leaderboard":
            await m.refreshLeaderboards(force: true)
            return "ok"
        case "server":
            // The key arrives as Documents/test/server-key.txt (scripts/test/connect-server.sh) and goes straight to the
            // Keychain; it's never echoed. The address is the Productium server, or with an argument a server on this
            // Mac (loopback only: the CI simulator's copy, ui-test.yml `local-server`).
            if !arg.isEmpty {
                guard let url = URL(string: arg), url.scheme == "http", ["127.0.0.1", "localhost"].contains(url.host ?? "")
                else { return "error: server [http://127.0.0.1:PORT]" }
                ClaudeClient.testServer = url
            }
            let file = Self.dir.appendingPathComponent("server-key.txt")
            if let key = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                ClaudeClient.shared.apiKey = key
            }
            try? FileManager.default.removeItem(at: file)
            guard ClaudeClient.shared.isConfigured else { return "error: no key (push server-key.txt first)" }
            // The local copy has no claude-server behind it; the Whiteboard routes are what it's for.
            if ClaudeClient.testServer != nil { return "ok: local server" }
            let check = await ClaudeClient.shared.verify()
            m.serverOnline = check == .ok
            return check == .ok ? "ok: connected to \(ClaudeClient.shared.baseURL?.host ?? "")" : "error: \(check) (online?)"
        case "board":
            // Opens the Board and waits (default 30 s) for its page to say it loaded; fails with the page's own error.
            dismissSheets()
            m.deepLink = "productium://board"
            let limit = Double(arg) ?? 30
            var waited = 0.0
            while waited < limit, m.boardStatus != "ready", !(m.boardStatus ?? "").hasPrefix("error") {
                await settle(0.5)
                waited += 0.5
            }
            if m.boardStatus == "ready" { return "ok: ready after \(Int(waited)) s" }
            return "error: board \(m.boardStatus ?? "never opened")\(waited >= limit ? " after \(Int(limit)) s" : "")"
        case "wait":
            await settle(Double(arg) ?? 1)
            return "ok"
        case "appearance":
            // v2.1 §10.2: every screen in light and dark.
            guard ["light", "dark"].contains(arg) else { return "error: appearance light|dark" }
            window?.overrideUserInterfaceStyle = arg == "dark" ? .dark : .light
            await settle(0.6)
            return "ok"
        case "textsize":
            // v2.1 §10.2: and at the largest Dynamic Type.
            guard ["default", "largest"].contains(arg) else { return "error: textsize default|largest" }
            m.testTextSize = arg == "largest" ? .accessibility5 : nil
            await settle(0.8)
            return "ok"
        case "shot":
            await settle(0.4)
            return screenshot(arg.isEmpty ? "shot" : arg) ? "ok" : "error: no window"
        case "dump":
            dump(arg.isEmpty ? "dump" : arg, m)
            return "ok"
        default:
            return "error: unknown command"
        }
    }

    private func settle(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
    }

    private func dismissSheets() {
        window?.rootViewController?.dismiss(animated: false)
    }

    /// What's on screen, sheets included, as the app draws it (works on the simulator and on a phone).
    private func screenshot(_ name: String) -> Bool {
        guard let w = window else { return false }
        let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
        guard let png = img.pngData() else { return false }
        return (try? png.write(to: Self.dir.appendingPathComponent("shots/\(name).png"))) != nil
    }

    /// The state as text a reader can check without the screen, plus the raw state.json.
    private func dump(_ name: String, _ m: AppModel) {
        let now = Date(), cal = m.cal
        let s = m.state
        var l: [String] = ["# \(name) at \(now.formatted(date: .abbreviated, time: .standard)) (\(TimeZone.current.identifier))",
                           "build: \(AppInfo.name) \(UpdateChecker.installed) (\(UpdateChecker.build)), onboarded: \(s.onboarded)",
                           "toast: \(m.toast ?? "none")"]
        if let r = m.running { l.append("running: \(r.title) since \(r.start.hm) [\(s.categories.pathText(r.category))]") }
        l.append("\n## Today")
        for d in m.dayEntries(now) {
            let kind = d.entry.isRunning ? "running" : d.isPlannedSession ? "planned" : d.assumed ? "assumed" : d.end <= now ? "done" : "later"
            l.append("\(d.start.hm)–\(d.end.hm) \(kind.padding(toLength: 8, withPad: " ", startingAt: 0)) \(d.title) [\(s.categories.pathText(d.category))]")
        }
        if let n = m.nowState(now: now) {
            l.append("now activity: \(n.card.kind.rawValue) “\(n.card.title)” " + n.card.buttons.map(\.label).joined(separator: " | ")
                     + (n.then.map { " → then \($0.kind.rawValue) at \(n.until?.hm ?? "?")" } ?? ""))
        }
        let r = m.rings(now)
        l.append("rings: work \(r.workLabel), tracked \(r.trackedLabel) (\(r.trackedSubtitle)), limit \(r.limitLabel)")
        l.append("grid: " + m.startButtons(now: now).row.map { $0.isPinned ? "\($0.title)📌" : $0.title }.joined(separator: ", "))
        let standing = m.standing(now: now)
        l.append("budget: share \(standing.share)m, done \(standing.done)m · \(standing.line)" + (standing.offer.map { " · offer: \($0.line)" } ?? ""))
        l.append("level: \(m.overallLevel.line) · streak \(m.streak)")
        l.append("\n## Plan (next 7 days)")
        for d in (s.plan.days ?? []).prefix(7) where d.share > 0 {
            l.append("\(d.day.formatted(.dateTime.weekday(.abbreviated))) \(d.share)m of \(d.cap)m: " + d.queue.map { "\($0.title) \($0.minutes)m" }.joined(separator: ", "))
        }
        for w in s.plan.warnings { l.append("note (\(w.level)): \(w.message)") }
        for d in m.fitDecisions { l.append("decision: \(d.message(now: now, calendar: m.cal))") }
        l.append("\n## Tasks")
        for t in s.items where t.isOpen {
            l.append("\(t.title) — due \(t.due.formatted(date: .abbreviated, time: .shortened)), \(TaskProgress.logged(t.id, entries: s.entries, now: now))/\(t.estimateMinutes)m"
                     + (s.taskHistory.warning(for: t).map { " ⚠︎ \($0)" } ?? ""))
        }
        l.append("\n## Learned")
        l.append("adherence \(Int(s.learned.adherence * 100))% over \(s.learned.adherenceSamples) sessions, good hours \(s.learned.goodHours()), focus \(Int(s.learned.focusMinutes))m, through \(s.learned.learnedThrough ?? "-")")
        if !m.approvals.isEmpty { l.append("\n## Waiting for approval"); l += m.approvals.map { "- \($0.why)" } }
        if let q = s.inference.pending.first { l.append("\n## Question\n\(q.question ?? q.kind.rawValue) answers: \(q.answers)") }
        for g in s.leaderboard.groups {
            l.append("\n## Group \(g.name)")
            for member in m.groupBoards[g.id]?.members ?? [] {
                l.append("\(member.name)\(member.id == g.memberId ? " (you)" : "") \(member.activity?.progress.budgetLine ?? "–")")
            }
        }
        if let t = s.conversation.turns.last { l.append("\n## Last box turn\n> \(t.text)\n< \(t.reply)") }
        l.append("\n## Telemetry (last 20)")
        l += s.telemetry.events.suffix(20).map { "\($0.at.hm) \($0.area.rawValue) \($0.name) \($0.detail.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))" }
        let dumps = Self.dir.appendingPathComponent("dumps")
        try? l.joined(separator: "\n").write(to: dumps.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: dumps.appendingPathComponent("\(name).state.json"))
        try? FileManager.default.copyItem(at: Persistence.url, to: dumps.appendingPathComponent("\(name).state.json"))
    }
}

extension AppModel {
    /// Dev builds: replace everything with a seeded state (the `scenario` and `reset` test commands).
    func loadScenario(_ s: AppState) {
        guard AppInfo.isDev else { return }
        state = s
        toast = nil
        pendingInvite = nil
        learnAdherence()
        replan()
        save()
        deepLink = "productium://today"
    }
}
