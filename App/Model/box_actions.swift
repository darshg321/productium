import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

extension AppModel {
    func clearUndo() {
        undoReceipt = nil
        undoSide = nil
        undoTurnId = nil
    }

    /// "school days Mon–Fri, sleep need 8h, sleep floor 7h, wake 6:45 on school days, notifications standard".
    var settingsLine: String {
        state.prefs.settingsLine(buttons: state.quickStarts.live.map(\.title), calendar: cal)
    }

    private var boxState: BoxState {
        var b = BoxState(entries: state.entries.filter { $0.source != .plan }, rules: state.rules, items: state.items,
                         categories: state.categories, dayRules: state.dayRules, sleepFloorMinutes: state.prefs.sleepFloorMinutes)
        b.planned = state.entries.filter { $0.source == .plan }
        b.quickStarts = state.quickStarts
        b.taskHistory = state.taskHistory
        b.learned = state.learned
        b.goals = state.goals
        b.places = state.placeBook
        b.categoryRules = state.categoryRules
        b.terms = state.prefs.terms ?? []
        if let v = state.visits.last, v.departure == nil { b.here = v }
        return b
    }

    private func absorb(_ b: BoxState) {
        if state.items != b.items {
            let previous = Dictionary(state.items.map { ($0.id, $0.state) }, uniquingKeysWith: { first, _ in first })
            let closed = Set(b.items.filter { !$0.isOpen && previous[$0.id] != $0.state }.map(\.id))
            if !closed.isEmpty { state.plan.blocks.removeAll { $0.itemId.map(closed.contains) ?? false } }
        }
        state.entries = b.entries + b.planned
        state.taskHistory = b.taskHistory
        state.learned = b.learned
        state.goals = b.goals
        state.placeBook = b.places
        state.items = b.items
        state.rules = b.rules
        state.categories = b.categories
        state.categoryRules = b.categoryRules
        state.dayRules = b.dayRules
        if b.terms != (state.prefs.terms ?? []) { state.prefs.terms = b.terms }
        if state.quickStarts != b.quickStarts { state.quickStarts = b.quickStarts }
    }

    func applyBoxOps(_ ops: [BoxOp], now: Date, approved: Bool = false) -> BoxReceipt {
        let (box, side) = BoxSideOps.split(ops)
        var bs = boxState
        let entriesBefore = bs.entries
        let runningBefore = TimeLog.running(entriesBefore)
        var receipt = BoxApplier.apply(box, to: &bs, now: now, calendar: cal, approved: approved)
        if !box.isEmpty { absorb(bs) }
        let held = approved ? [] : side.filter(BoxSideOps.routineSetting)
        receipt.held += held.map { op in
            let name = op.fields.title?.plainKey == "plansleep" ? "Plan sleep" : "Assume daily routines"
            return HeldOp(op: op, why: "Set \(name) to \(op.fields.text ?? "")")
        }
        let ready = approved ? side : side.filter { !BoxSideOps.routineSetting($0) }
        if !ready.isEmpty {
            var me = aboutMe
            let result = BoxSideOps.apply(ready, to: &state, aboutMe: &me, now: now, calendar: cal, approved: approved)
            receipt.lines += result.lines
            receipt.problems += result.problems
            if me != aboutMe { aboutMe = me }
        }
        if !receipt.links.isEmpty { taskLinks = receipt.links }
        if bs.entries != entriesBefore {
            if runningBefore?.id != running?.id { resumedEnds = nil }
            let sleep = { (es: [Entry]) in Set(es.filter { $0.category == CategoryTree.sleep && $0.source != .plan }) }
            if sleep(entriesBefore) != sleep(state.entries) { estimateSleep() }
            afterLogChange()
        }
        return receipt
    }

    private func snapshotSide() -> SideSnapshot {
        SideSnapshot(moods: state.moods, screen: state.screen, screenAverages: state.screenAverages,
                     scrollingApps: state.scrollingApps, prefs: state.prefs, policy: state.policy, aboutMe: aboutMe, quickStarts: state.quickStarts)
    }

    @discardableResult
    private func dump(_ item: OutboxItem) async -> Bool {
        let raw = item.boxText(now: Date(), calendar: cal)
        let images = item.images ?? []
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !images.isEmpty else { return false }
        busy.insert(.dump)
        boxEcho = text.isEmpty ? "Screenshot" : text
        boxStream = nil
        defer { busy.remove(.dump); boxEcho = nil; boxStream = nil }
        let now = Date()
        // A conversation whose cache has expired is archived, not replayed cold.
        var conversation = state.conversation, archive = state.archive
        if conversation.startFreshIfCold(archive: &archive, now: now) {
            state.conversation = conversation
            state.archive = archive
            log(.box, "conversation_archived", ["why": "cache expired"])
        }
        let revisionId = revisableTurn(for: item)
        let bs = boxState
        var input = BoxContextInput(now: now, calendar: cal, state: bs,
                                    aboutMe: aboutMe.markdown, settings: settingsLine)
        input.trackRecord = state.taskHistory.summary()
        input.plan = state.plan
        input.mood = state.moods.last { cal.isDate($0.at, inSameDayAs: now) }
        input.next = nextActions.first
        input.standing = dayStanding(now: now).line
        let context = BoxContext.make(input)
        var route = BoxRouting.route(text: text, images: images.count, hackClub: aiProvider == .hackClub)
        var (req, content) = BoxTurn.request(state.conversation, context: context, text: text, images: images,
                                             model: route.model, effort: route.effort, canRevise: revisionId != nil, now: now)
        do {
            let tz = cal.timeZone
            let sent = SuspendingClock.now
            var (result, res, tokens) = try await ClaudeClient.shared.send(req, feature: .box, onReply: { [weak self] words in
                self?.boxStream = words
            }) { BoxResult.read($0, timeZone: tz) }
            let took = sent.duration(to: .now)
            providerMs = Int(took.components.seconds * 1000 + took.components.attoseconds / 1_000_000_000_000_000)
            guard state.outbox.items.contains(where: { $0.id == item.id }) else { return false }
            let turnId = UUID()
            let callId = lastBoxCall.flatMap { $0.ok ? $0.id : nil }
            let revised = result.revisePrevious && revisionId != nil && revisionId == undoTurnId
                && revisionId == state.conversation.turns.last?.id
            if revised { undo(replanAfter: false) }
            let side = snapshotSide()
            let itemsBefore = state.items
            let beforeIds = Set(itemsBefore.map(\.id))
            var (applied, ops) = applyTurnOps(result, revised: revised, item: item, images: images, now: now)
            // Sonnet's ops all failed or couldn't be read: nothing changed, so Opus reads the message once more
            // (on DeepSeek too: Claude is the stronger second reader).
            if BoxRouting.shouldEscalate(route: route, asked: result.ops.count, receipt: applied, unreadable: result.unreadable.count) {
                route = BoxRouting.route(text: text, images: images.count, retry: true)
                boxStream = nil
                let again = BoxTurn.request(state.conversation, context: context, text: text + "\n" + BoxRouting.retryNote(applied),
                                            images: images, model: route.model, effort: route.effort, canRevise: false, now: now)
                if let second = try? await ClaudeClient.shared.send(again.0, feature: .box, viaClaude: aiProvider == .deepseek,
                                                                    read: { BoxResult.read($0, timeZone: tz) }) {
                    (req, content) = again
                    (result, res) = (second.value, second.response)
                    tokens = tokens + second.tokens
                    (applied, ops) = applyTurnOps(result, revised: false, item: item, images: images, now: now)
                    log(.box, "escalated", ["model": route.model, "lines": "\(applied.lines.count)"])
                }
            }
            var receipt = applied
            noteFacts(result, receipt: &receipt, now: now)
            let reply = boxReply(result, truncated: res.isTruncated, receipt: &receipt, beforeIds: beforeIds, now: now)
            askForAlarmsIfWanted()
            Avoidance.recordDueMoves(before: itemsBefore, after: &state.items, at: now, reason: text)
            estimateSleep()
            BoxTurn.record(&state.conversation, at: now, text: text, content: content, response: res, result: result,
                           receipt: receipt, context: context, turnId: turnId, callId: callId, reply: reply)
            if let i = state.conversation.turns.lastIndex(where: { $0.id == turnId }) {
                state.conversation.turns[i].images = images
                state.conversation.turns[i].tokens = tokens
            }
            state.telemetry.boxTurn(receipt, turnId: turnId, message: text, ops: ops, at: now)
            for bad in result.unreadable { log(.gap, "unreadable_op", level: .warn, ["turn": turnId.uuidString, "op": bad]) }
            if let g = result.gap { state.telemetry.gap(g, said: reply, turnId: turnId, at: now) }
            keepForUndo(receipt, turnId: turnId, side: side, revised: revised)
            state.approvals += Approvals.from(receipt.held, turnId: turnId, at: now)
            state.outbox.sent(item.id)
            commit(.replan)
            for item in state.items where !beforeIds.contains(item.id) { followUp(new: item) }
            return true
        } catch {
            boxFailed(error, text: text)
            return false
        }
    }

    /// The last turn, while it can still be undone and this message came within 10 minutes of it.
    private func revisableTurn(for item: OutboxItem) -> UUID? {
        let previous = state.conversation.turns.last
        return previous.flatMap { turn in
            turn.id == undoTurnId && (0...600).contains(item.at.timeIntervalSince(turn.at)) && undoReceipt != nil
                ? turn.id : nil
        }
    }

    private func applyTurnOps(_ result: BoxResult, revised: Bool, item: OutboxItem, images: [AIImage], now: Date) -> (BoxReceipt, [BoxOp]) {
        let proposed = !result.revisePrevious || revised ? result.ops : []
        let entries = state.entries
        let completion = item.context == nil && images.isEmpty ? item.text : ""
        let ops = proposed.compactMap { BoxTurn.completedActivity($0, text: completion, entries: entries, now: now) }
        var receipt = applyBoxOps(ops, now: now)
        if ops.count != proposed.count { receipt.problems.append("Couldn't log that without changing another entry.") }
        if revised { receipt.lines.insert("Undid the previous turn.", at: 0) }
        if result.revisePrevious && !revised { receipt.problems.append("The previous turn can no longer be undone.") }
        if !result.revisePrevious || revised { clearUndo() }
        return (receipt, ops)
    }

    private func noteFacts(_ result: BoxResult, receipt: inout BoxReceipt, now: Date) {
        var me = aboutMe
        for f in result.revisePrevious ? [] : result.facts {
            switch me.apply(f, by: .box, now: now) {
            case .success(let line): if line.hasPrefix("Noted") { receipt.lines.append(line) }
            case .failure(let why): receipt.problems.append("Didn't note “\(f.text.prefix(60))”: \(why)")
            }
        }
        if me != aboutMe { aboutMe = me }
    }

    private func boxReply(_ result: BoxResult, truncated: Bool, receipt: inout BoxReceipt, beforeIds: Set<UUID>, now: Date) -> String {
        // Queries: the app computes every number; the reply's {q1.total} etc. are filled from the results.
        var reply = result.reply
        if !result.queries.isEmpty {
            let results = result.queries.map {
                TimeQueryEngine.run($0, entries: state.entries, items: state.items, tree: state.categories, now: now,
                                    book: state.dayRules, calendar: cal)
            }
            reply = QueryText.fill(reply, results)
            receipt.problems += results.flatMap(\.problems)
        }
        // H2: the facts for a kind they usually drop are the app's own numbers.
        let added = state.items.filter { !beforeIds.contains($0.id) }
        if let note = state.taskHistory.note(for: added, reply: reply) { reply += (reply.isEmpty ? "" : " ") + note }
        if reply.isEmpty {
            reply = receipt.lines.isEmpty && receipt.held.isEmpty ? "I couldn't find anything to change in that. Try saying it another way." : "Done."
        }
        reply = receipt.honest(reply, asked: result.ops.count)
        if truncated { reply += " That was a lot at once, so I may have missed the end. Check the list and send the rest again." }
        return reply
    }

    private func keepForUndo(_ receipt: BoxReceipt, turnId: UUID, side: SideSnapshot, revised: Bool) {
        if receipt.lines.count > (revised ? 1 : 0) || !receipt.held.isEmpty || !receipt.before.isEmpty
            || !receipt.tasksBefore.isEmpty || !receipt.rulesBefore.isEmpty {
            undoTurnId = turnId
            undoReceipt = receipt
            undoSide = side
        }
    }

    private func boxFailed(_ error: Error, text: String) {
        let ai = error as? AIError
        if case .subscriptionLimit(let reset)? = ai {
            serverReset = reset
            LocalStore.defaults.set(reset, forKey: LocalStore.Key.serverReset)
            BackgroundRefresh.schedule(outboxAt: reset)
        }
        log(.box, "failed", level: .error, ["message": text, "error": ai?.detail ?? error.localizedDescription])
        lastDumpError = ai?.errorDescription ?? error.localizedDescription
        commit(.save)
        if let d = ai?.detail {
            try? Data(d.utf8).write(to: Persistence.url.deletingLastPathComponent().appendingPathComponent("last-ai-error.txt"))
        }
    }

    // MARK: Outbox

    static let queuedReply = "Saved, will send when online."

    @discardableResult
    func submit(_ raw: String, images: [AIImage] = [], source: OutboxItem.Source = .app, context: String? = nil) async -> Bool {
        let tapped = SuspendingClock.now
        func ms(_ since: SuspendingClock.Instant) -> String {
            let d = since.duration(to: .now)
            return "\(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)"
        }
        if images.isEmpty, context == nil,
           let command = LocalCommand.parse(raw, grid: state.quickStarts, items: state.items, running: running, now: Date(), calendar: cal) {
            runLocal(command, text: raw.trimmingCharacters(in: .whitespacesAndNewlines))
            log(.box, "timing", ["lane": "local", "receiptMs": ms(tapped)])
            return true
        }
        let count = state.outbox.items.count
        guard let id = state.outbox.add(raw, images: images, source: source, context: context, at: Date()),
              let item = state.outbox.items.first(where: { $0.id == id }) else { return false }
        if let error = saveNow() {
            log(.storage, "save_failed", level: .error, ["error": error])
            if state.outbox.items.count > count { state.outbox.sent(id) }
            toast = "Couldn't save your message. Try again."
            boxPhase = .failed("Couldn't save your message. Try again.")
            return false
        }
        let savedMs = ms(tapped)
        boxPhase = .saved
        providerMs = nil
        let ok = await sendQueued(item)
        if ok {
            let turn = state.conversation.turns.last
            boxPhase = approvals.contains { $0.turnId == turn?.id && turn != nil } ? .needsChoice
                : .done(turn?.applied.changes.last ?? turn?.reply ?? "Done.")
        } else {
            boxPhase = .failed(state.outbox.items.first { $0.id == id }?.lastError ?? "Couldn't send. It's saved and will retry.")
        }
        log(.box, "timing", ["lane": "model", "savedMs": savedMs, "providerMs": providerMs.map(String.init) ?? "",
                             "receiptMs": ms(tapped), "ok": "\(ok)"].filter { !$0.value.isEmpty })
        if source != .app {
            let turn = ok ? state.conversation.turns.last : nil
            NotificationService.receipt(turn?.applied.changes.last ?? turn?.reply ?? Self.queuedReply, body: turn?.reply)
        }
        if !busy.contains(.dump), !state.outbox.untried(now: Date()).isEmpty {
            Task { await flushOutbox() }
        }
        log(.box, "submitted", ["source": source.rawValue, "ok": "\(ok)", "outbox": "\(state.outbox.items.count)"])
        return ok
    }

    /// v2.0 §5.5: the lane with no model. The message is echoed with one chip and an Undo.
    func runLocal(_ command: LocalCommand, text: String) {
        let now = Date(), before = running, side = snapshotSide()
        clearUndo()
        let receipt = applyBoxOps(command.ops(calendar: cal), now: now, approved: true)
        let chip = receipt.problems.first ?? command.chip(calendar: cal)
        let turnId = state.conversation.addLocal(text: text, reply: chip, receipt: receipt, at: now)
        if receipt.problems.isEmpty {
            undoReceipt = receipt
            undoSide = side
            undoTurnId = turnId
        }
        switch command {
        case .stop:
            if let before { stoppedTracking(before) }
        case .start, .startTask, .startedAt: Haptics.start()
        case .logged, .done, .mood: Haptics.tap()
        }
        boxPhase = .done(chip)
        commit(.replan, log: LogLine(.box, "local", ["text": text, "chip": chip]))
    }

    /// "Count toward Study for Data test?" answered.
    func answerTaskLink(_ link: TaskLinkSuggestion, yes: Bool) {
        taskLinks.removeAll { $0.id == link.id }
        guard yes, TaskLink.confirm(link, entries: &state.entries, items: state.items, tree: state.categories) else { return }
        commit(.replan, log: LogLine(.log, "task_linked", ["task": link.taskId.uuidString]))
    }

    /// Something was started, stopped or logged: it answers any tracking prompt, the start gets a button (D2), and
    /// iOS learns the pattern (M4 donations). The Live Activity is renewed by the replan that follows.
    func afterLogChange() {
        let now = Date()
        state.quickStarts.suggestFromLog(state.entries, now: now)
        state.prompts.answered.append(now)
        NotificationService.clearDelivered(prefixes: ["track."])
        if let r = running {
            state.paused = nil
            state.quickStarts.noteStart(r, at: Date())
            Donations.started(r.title)
            if r.category == CategoryTree.unlabelled, !r.filedByYou, OnDeviceModel.available { Task { await fileOnDevice(r.id) } }
        } else {
            Donations.stopped()
        }
    }

    var activeServerReset: Date? {
        guard aiProvider == .server, let reset = serverReset, reset > Date() else { return nil }
        return reset
    }

    private func failOutbox(_ id: UUID) {
        let reset = activeServerReset
        let error = (lastDumpError ?? "Couldn't reach Claude.") + (reset == nil ? "" : " Your message is saved and will be sent then.")
        state.outbox.failed(id, error: error, at: Date(), retryAt: reset)
        commit(.save)
    }

    func sendQueued(_ item: OutboxItem) async -> Bool {
        guard !busy.contains(.dump), state.outbox.items.contains(where: { $0.id == item.id }) else { return false }
        if let reset = activeServerReset {
            let message = AIError.subscriptionLimit(reset).localizedDescription + " Your message is saved and will be sent then."
            state.outbox.deferUntil(reset, error: message, for: item.id)
            commit(.save)
            return false
        }
        boxPhase = .working
        // Out of background time: the send is cancelled and the item stays in the outbox for the next flush.
        let send = Task { await dump(item) }
        let bg = BoxBackgroundTask("box") { send.cancel() }
        let sent = await withTaskCancellationHandler { await send.value } onCancel: { send.cancel() }
        if !sent { failOutbox(item.id) }
        // The reply and the outbox item's removal are on disk together before iOS may suspend the app.
        saveNow()
        bg.end()
        return sent
    }

    /// Replies saved while offline go out now (launch, foreground, background refresh).
    func flushOutbox() async {
        for item in state.outbox.due(now: Date()) {
            guard state.outbox.items.contains(where: { $0.id == item.id }) else { continue }
            log(.box, "outbox_retry", ["attempts": "\(item.attempts)", "age": "\(Int(Date().timeIntervalSince(item.at) / 60))m"])
            if !(await sendQueued(item)) { break }
        }
    }

    /// The student has an alarm of their own: make sure iOS has been asked to allow alarms.
    private func askForAlarmsIfWanted() {
        guard state.entries.contains(where: { $0.source != .plan && $0.alert?.kind == .alarm }) else { return }
        Task { _ = await AlarmService.requestAuthorization() }
    }

    // MARK: Charts (F3)

    func run(_ q: TimeQuery) -> QueryResult {
        TimeQueryEngine.run(q, entries: state.entries, items: state.items, tree: state.categories, now: Date(),
                            book: state.dayRules, calendar: cal)
    }

    /// Changes waiting for Approve / Decline (risky box ops, alarms the insight pass proposed), newest first.
    var approvals: [Approval] { Approvals.live(state.approvals, now: Date()).sorted { $0.at > $1.at } }

    /// Approve: applies the ops as they were asked (they were held, not changed). An alarm turns Full-Screen
    /// Alarms on if it was off (J2: Allow is the one tap).
    func approve(_ id: UUID) {
        guard let a = state.approvals.first(where: { $0.id == id }) else { return }
        state.approvals.removeAll { $0.id == id }
        let receipt = applyBoxOps(a.ops, now: Date(), approved: true)
        if a.addsAlarm {
            if !state.integrations.alarms {
                state.integrations.alarms = true
                log(.alarm, "turned_on_by_allow")
            }
            Task { _ = await AlarmService.requestAuthorization() }
        }
        commit(.replan, log: LogLine(.box, "approved", ["source": a.source.rawValue, "why": a.why, "lines": receipt.lines.joined(separator: " | "),
                                                        "problems": receipt.problems.joined(separator: " | ")]),
               toast: receipt.lines.first ?? "Done.")
    }

    func decline(_ id: UUID) {
        guard let a = state.approvals.first(where: { $0.id == id }) else { return }
        state.approvals.removeAll { $0.id == id }
        commit(.save, log: LogLine(.box, "declined", ["source": a.source.rawValue, "why": a.why]))
    }

    func undo(replanAfter: Bool = true) {
        guard let receipt = undoReceipt, let id = undoTurnId else { return }
        var bs = boxState
        BoxApplier.undo(receipt, in: &bs)
        absorb(bs)
        if let s = undoSide {
            state.moods = s.moods; state.screen = s.screen; state.screenAverages = s.screenAverages
            state.scrollingApps = s.scrollingApps; state.prefs = s.prefs; state.policy = s.policy
            state.quickStarts = s.quickStarts
            if aboutMe != s.aboutMe { aboutMe = s.aboutMe }
        }
        if let i = state.conversation.turns.firstIndex(where: { $0.id == id }) {
            state.conversation.turns[i].applied.problems.append("The student undid all of these changes")
            state.conversation.turns[i].applied.changes = state.conversation.turns[i].applied.changes.map { "(undone) " + $0 }
        }
        state.approvals.removeAll { $0.turnId == id }
        log(.box, "undo", ["turn": id.uuidString])
        clearUndo()
        if replanAfter { replan() }
    }

    func clearConversation() {
        state.archive.archive(state.conversation, now: Date())
        state.conversation = Conversation(startedAt: Date())
        clearUndo()
        commit(.save)
    }

    func resumeConversation(_ id: UUID) {
        guard var c = state.archive.remove(id) else { return }
        state.archive.archive(state.conversation, now: Date())
        c.archivedAt = nil
        state.conversation = c
        clearUndo()
        commit(.save)
    }

    func deleteArchivedConversation(_ id: UUID) {
        _ = state.archive.remove(id)
        commit(.save)
    }

    // MARK: G10: the outbox

    func resendOutbox(_ id: UUID) {
        guard let item = state.outbox.items.first(where: { $0.id == id }) else { return }
        Task { _ = await sendQueued(item) }
    }

    func discardOutbox(_ id: UUID) {
        state.outbox.sent(id)
        commit(.save, log: LogLine(.box, "outbox_deleted"))
    }
}

/// A UIKit background task that ends exactly once: when the work is done, or when iOS's time runs out (after `onExpiry`).
@MainActor private final class BoxBackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String, onExpiry: @escaping @MainActor @Sendable () -> Void) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                onExpiry()
                self?.end()
            }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
