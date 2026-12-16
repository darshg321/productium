import Foundation

extension BoxApplier.Ctx {
    // MARK: Tasks

    mutating func addTask(_ f: BoxFields, _ s: inout BoxState) {
        guard let title = f.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
              let due = dueDate(f.due, f) else { return problem("A task needs a title and a due time") }
        var item = WorkItem(title: String(title.prefix(120)), kind: f.kind.flatMap(TaskKind.init(rawValue:)) ?? .other,
                            due: due, estimateMinutes: f.minutes, importance: f.importance ?? 3,
                            difficulty: f.difficulty ?? 2, topics: f.topics ?? [], notes: f.note, source: .ai, createdAt: now)
        item.category = f.category.map { s.categories.purposeNode(for: category($0, fallback: CategoryTree.studying, &s), item: item) }
            ?? s.categories.fileTask(item)
        item.maxMinutesPerDay = f.maxMinutesPerDay
        item.sessionMinutes = f.sessionMinutes.flatMap { $0 > 0 ? max(Planner.minChunk, $0) : nil }
        item.firstStep = f.firstStep
        item.notBefore = time(f.notBefore, f)
        // v2.1 §4.3: details are asked after the task is added, on the Board or the phone.
        if TaskDetailEstimates.asks(item) { item.needsDetails = true }
        // v1.6 B2: the same work due the same day (the calendar's test and "study for the test") is one task.
        let addedThisTurn = Set(r.tasksBefore.compactMap { $0.value == nil ? $0.key : nil })
        if let j = TaskMatch.twin(of: item, in: s.items, calendar: cal, skipping: addedThisTurn) {
            snapTask(s.items[j].id, s)
            var t = s.items[j]
            if let m = f.minutes {
                let total = t.source == .calendar ? max(5, m) : max(t.estimateMinutes, m)
                if total != t.estimateMinutes { t.reviseEstimate(total) }
            }
            if t.category == nil { t.category = item.category }
            t.maxMinutesPerDay = item.maxMinutesPerDay ?? t.maxMinutesPerDay
            t.sessionMinutes = item.sessionMinutes ?? t.sessionMinutes
            t.firstStep = item.firstStep ?? t.firstStep
            t.notBefore = item.notBefore ?? t.notBefore
            s.items[j] = t
            setSubtasks(f, parent: t, &s)
            return r.lines.append("Added to \(t.title), \(minutesLabel(t.estimateMinutes))")
        }
        r.tasksBefore[item.id] = .some(nil)
        s.items.append(item)
        setSubtasks(f, parent: item, &s)
        r.lines.append("Task: \(item.title), \(minutesLabel(item.estimateMinutes)), due \(DateFormatter.local("EEE d MMM H:mm", cal).string(from: due))")
    }

    mutating func changeTask(_ op: BoxOp, _ s: inout BoxState) {
        guard let i = task(op.ref, s) else { return problem("Couldn't find task \(op.ref ?? "?")") }
        snapTask(s.items[i].id, s)
        let f = op.fields
        switch op.verb {
        case .done, .drop:
            if op.verb == .done, let running = TimeLog.running(s.entries), running.taskId == s.items[i].id,
               now.timeIntervalSince(running.start) < TimeLog.taskDoneSeconds {
                stop(BoxFields(), &s)
                r.lines.append("Stopped \(s.items[i].title); the task is still open")
                return
            }
            finishTask(i, done: op.verb == .done, why: f.note, &s)
            return
        default: break
        }
        var t = s.items[i]
        // v1.5: "it isn't actually done" puts a finished or cleared task back.
        if ["reopen", "open", "not done"].contains(f.text?.lowercased() ?? "") {
            guard !t.isOpen else { return }
            reopenTask(i, &s)
            if let parent = t.parentId, let j = s.items.firstIndex(where: { $0.id == parent && $0.isDone }) {
                reopenTask(j, &s)
            }
            return r.lines.append("Reopened: \(t.title)")
        }
        if let v = f.title { t.title = String(v.prefix(120)) }
        if let v = dueDate(f.due, f) { t.due = v }
        if let v = f.minutes { t.reviseEstimate(v) }
        if let v = f.kind.flatMap(TaskKind.init(rawValue:)) { t.kind = v }
        if let v = f.difficulty { t.difficulty = max(1, min(3, v)) }
        if let v = f.importance { t.importance = max(1, min(5, v)) }
        if let v = f.maxMinutesPerDay { t.maxMinutesPerDay = v > 0 ? v : nil }
        if let v = f.sessionMinutes { t.sessionMinutes = v > 0 ? max(Planner.minChunk, v) : nil }
        if let v = f.firstStep { t.firstStep = v.isEmpty ? nil : v }
        if let v = f.notBefore { t.notBefore = v.isEmpty ? nil : time(v, f) }
        if let v = f.note { t.notes = v }
        if let v = f.topics { t.topics = v }
        if let c = f.category { t.category = s.categories.purposeNode(for: category(c, fallback: CategoryTree.studying, &s), item: t) }
        s.items[i] = t
        setSubtasks(f, parent: t, &s)
        r.lines.append("Changed task \(t.title)")
    }

    mutating func setSubtasks(_ fields: BoxFields, parent: WorkItem, _ s: inout BoxState) {
        guard fields.subtasks != nil || fields.subtaskMinutes != nil else { return }
        guard parent.parentId == nil, parent.isOpen else { return problem("Subtasks need an open parent task") }
        let each = fields.subtaskMinutes.map { max(5, $0) }
        if let each {
            for i in s.items.indices where s.items[i].parentId == parent.id && s.items[i].isOpen {
                snapTask(s.items[i].id, s)
                s.items[i].reviseEstimate(each)
            }
            if fields.subtasks == nil && !s.items.contains(where: { $0.parentId == parent.id && $0.isOpen }) {
                problem("No open subtasks on \(parent.title)")
            }
        }
        let specs = (fields.subtasks ?? []).prefix(30)
        let share = max(5, parent.estimateMinutes / max(1, specs.count))
        var previous = s.items.filter { $0.parentId == parent.id }.max(by: WorkItem.stepOrder)?.id
        for (k, spec) in specs.enumerated() {
            let title = String(spec.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            guard !title.plainKey.isEmpty else { continue }
            if let i = s.items.firstIndex(where: { $0.parentId == parent.id && $0.title.plainKey == title.plainKey }) {
                guard s.items[i].isOpen, let minutes = spec.minutes else { continue }
                snapTask(s.items[i].id, s)
                s.items[i].reviseEstimate(minutes)
            } else {
                let item = WorkItem.step(of: parent, title: title, minutes: spec.minutes ?? each ?? share, after: previous,
                                         source: .ai, createdAt: now.addingTimeInterval(Double(k) * 0.001))
                previous = item.id
                snapTask(item.id, s)
                s.items.append(item)
                r.lines.append("Subtask: \(title), \(minutesLabel(item.estimateMinutes))")
            }
        }
    }

    mutating func finishTask(_ i: Int, done: Bool, why: String?, _ s: inout BoxState) {
        let target: TaskState = done ? .done : .dropped
        guard s.items[i].state != target else { return }
        let id = s.items[i].id
        snapTask(id, s)
        if TimeLog.running(s.entries)?.taskId == id { stop(BoxFields(), &s, minimumDuration: done ? TimeLog.taskDoneSeconds : TimeLog.mistapSeconds) }
        let old = s.entries
        r.plannedRemoved += s.planned.filter { $0.taskId == id && Sessions.isUnworkedPlan($0) }
        Sessions.clearPlanned(of: id, in: &s.entries)
        Sessions.clearPlanned(of: id, in: &s.planned)
        snapAll(old, s.entries)
        s.items[i].state = target
        s.items[i].doneAt = now
        let t = s.items[i]
        snapTaskRecord(id, s)
        let record = TaskHistory.record(t, why: why, entries: s.entries, now: now, calendar: cal)
        s.taskHistory.add(record)
        if done, let parent = t.parentId, !s.items.contains(where: { $0.parentId == parent && $0.isOpen }),
           let j = s.items.firstIndex(where: { $0.id == parent }) {
            finishTask(j, done: true, why: nil, &s)
        }
        r.lines.append("\(done ? "Done" : "Dropped"): \(t.title)")
    }

    mutating func snapTaskRecord(_ id: UUID, _ s: BoxState) {
        if r.taskRecordsBefore[id] == nil {
            r.taskRecordsBefore[id] = .some(s.taskHistory.records.first { $0.id == id })
        }
    }

    mutating func reopenTask(_ i: Int, _ s: inout BoxState) {
        let id = s.items[i].id
        snapTask(id, s)
        snapTaskRecord(id, s)
        s.items[i].state = .open
        s.items[i].doneAt = nil
        s.taskHistory.records.removeAll { $0.id == id }
    }

    /// A task and its steps; their unworked planned sessions go too (logged time stays in the log).
    mutating func removeTask(_ op: BoxOp, _ s: inout BoxState) {
        guard let i = task(op.ref, s) else { return problem("Couldn't find task \(op.ref ?? "?")") }
        let id = s.items[i].id
        r.lines.append("Deleted task \(s.items[i].title)")
        let ids = Set(s.items.filter { $0.id == id || $0.parentId == id }.map(\.id))
        for t in ids { snapTask(t, s) }
        let old = s.entries
        r.plannedRemoved += s.planned.filter { $0.taskId.map(ids.contains) == true && Sessions.isUnworkedPlan($0) }
        for t in ids {
            Sessions.clearPlanned(of: t, in: &s.entries)
            Sessions.clearPlanned(of: t, in: &s.planned)
        }
        snapAll(old, s.entries)
        s.items.removeAll { ids.contains($0.id) }
    }
}
