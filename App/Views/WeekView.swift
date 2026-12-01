import SwiftUI
import ProductiumCore

/// One screen, no modes (v1.1 Part I): a week strip on top and the selected day on an hour grid below (design S1).
struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var weekStart = ScheduleView.week(of: Date())
    @State private var forward = true

    static func week(of d: Date) -> Date {
        let cal = Calendar.current
        return cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStrip(selected: selected, weekStart: $weekStart)
                Divider()
                ZStack {
                    DayEntryList(day: day)
                        .id(day)
                        .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading),
                                                removal: .move(edge: forward ? .leading : .trailing)))
                }
                .clipped()
                .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { v in
                    let w = v.translation.width
                    guard abs(w) > 80, abs(w) > abs(v.translation.height) * 2 else { return }
                    step(w < 0 ? 1 : -1)
                })
            }
            .background(Theme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !Calendar.current.isDateInToday(day) || weekStart != ScheduleView.week(of: Date()) {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Today") { go(to: Date()) }
                    }
                }
            }
            .usageMeter()
        }
    }

    private var selected: Binding<Date> { Binding(get: { day }, set: { go(to: $0) }) }

    /// Slides the grid in from the side the new day is on. The direction is set a frame before the day changes so
    /// the outgoing grid leaves the right way too.
    private func go(to date: Date) {
        let new = Calendar.current.startOfDay(for: date)
        guard new != day || ScheduleView.week(of: new) != weekStart else { return }
        forward = new > day
        DispatchQueue.main.async {
            withAnimation(.snappy) {
                day = new
                weekStart = ScheduleView.week(of: new)
            }
        }
    }

    /// Swiping the day grid moves a day, and the week strip follows.
    private func step(_ days: Int) {
        go(to: Calendar.current.date(byAdding: .day, value: days, to: day) ?? day)
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

struct WeekStrip: View {
    @Environment(AppModel.self) private var model
    @Binding var selected: Date
    @Binding var weekStart: Date

    var body: some View {
        let cal = Calendar.current
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
        let marks = model.memo("weekStrip-\(Int(weekStart.timeIntervalSince1970))", now: Date()) { days.map { (turn: rotation($0), due: hasDue($0)) } }
        HStack(spacing: 4) {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous week")
            ForEach(days, id: \.self) { d in
                let i = days.firstIndex(of: d) ?? 0
                let on = cal.isDate(d, inSameDayAs: selected)
                let today = cal.isDateInToday(d)
                let due = marks[safe: i]?.due ?? false
                let turn = marks[safe: i]?.turn
                Button { withAnimation(.snappy) { selected = d } } label: {
                    VStack(spacing: 4) {
                        Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Text(d.formatted(.dateTime.day())).font(.title3.weight(on || today ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(on ? Color(.systemBackground) : (today ? .red : .primary))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(on ? (today ? Color.red : Color.primary) : Color.clear))
                        HStack(spacing: 2) {
                            if let r = turn { Text("D\(r)").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary) }
                            Circle().fill(Color.orange).frame(width: 5, height: 5).opacity(due ? 1 : 0)
                        }
                        .frame(height: 10)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(d, today: today, turn: turn, due: due))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Next week")
        }
        .font(.subheadline)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color(.systemBackground))
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            if v.translation.width < -40 { shift(1) } else if v.translation.width > 40 { shift(-1) }
        })
    }

    private func label(_ d: Date, today: Bool, turn: Int?, due: Bool) -> String {
        var parts = [d.formatted(.dateTime.weekday(.wide).month().day())]
        if today { parts.append("today") }
        if let turn { parts.append("Day \(turn)") }
        if due { parts.append("something due") }
        return parts.joined(separator: ", ")
    }

    private func hasDue(_ d: Date) -> Bool {
        model.state.items.contains { $0.isOpen && $0.parentId == nil && Calendar.current.isDate($0.due, inSameDayAs: d) }
    }

    /// G2: Day 1 / Day 2 of a rotating timetable.
    private func rotation(_ d: Date) -> Int? {
        Rotation.day(d, entries: model.state.entries, tree: model.state.categories, book: model.state.dayRules, calendar: .current)
    }

    /// A week back or forward opens that week's first day.
    private func shift(_ weeks: Int) {
        let cal = Calendar.current
        withAnimation(.snappy) {
            weekStart = cal.date(byAdding: .weekOfYear, value: weeks, to: weekStart) ?? weekStart
            selected = weekStart
        }
    }
}


// MARK: - Design S1: the day as Calendar draws it, blocks to scale on an hour grid

/// One day of Schedule: the plan's rows (left) and what happened (right).
struct ScheduleDayData {
    let rows: [DayEntry]
    let planned: [DayEntry]
    let worked: Set<String>
    let actual: [LogSlice]
    let gaps: [LogSlice]

    init(_ state: AppState, span: DateInterval, now: Date, calendar cal: Calendar) {
        rows = Days.expand(state.entries, in: span, now: now, book: state.dayRules, calendar: cal, keepWorkedPlans: true)
        let planned = rows.filter(\.showsAsPlanned)
        let slices = TimeLog.past(state.entries, in: span, now: now, book: state.dayRules, calendar: cal)
        var youByTask: [UUID: [LogSlice]] = [:]
        for s in slices { if let t = s.entry?.taskId, s.entry?.source == .you { youByTask[t, default: []].append(s) } }
        worked = Set(planned.filter { p in
            guard let task = p.taskId else { return false }
            return youByTask[task]?.contains { $0.start < p.end && $0.end > p.start } ?? false
        }.map(\.id))
        self.planned = planned
        // v1.7.4: everything that happened is on the right, planned things that happened too.
        actual = slices.filter { $0.entry != nil }
        gaps = slices.filter { $0.entry == nil }
    }
}

/// Past (solid tint), assumed (paler, until you say yes or no), running (live), planned (dashed outline), untracked
/// stretches (dashed gray, tap to fill in) and a red now line. Tap a block for the entry sheet; long press for yes/no.
struct DayEntryList: View {
    @Environment(AppModel.self) private var model
    let day: Date
    @State private var editing: DayEntry?
    @State private var filling: LogSlice?
    @State private var sleepSettings = false
    @AppStorage("schedule.zoom") private var zoom: Double = 1
    @State private var pinch: CGFloat = 1

    static let hourHeight: CGFloat = 64
    static let gutter: CGFloat = 52
    static let zoomRange: ClosedRange<Double> = 0.5...3

    /// Pinch to zoom the hour grid; the zoom is kept.
    private var hourHeight: CGFloat {
        Self.hourHeight * CGFloat(min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, zoom * Double(pinch))))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let now = ctx.date
            let cal = Calendar.current
            let span = Days.dayInterval(day, cal)
            // v1.7.6: worked out once per minute and log change, not on every redraw (pinching redraws each frame).
            let d = model.memo("scheduleDay-\(Int(span.start.timeIntervalSince1970))", now: now) {
                ScheduleDayData(model.state, span: span, now: now, calendar: cal)
            }
            let rows = d.rows, planned = d.planned, worked = d.worked, actual = d.actual, gaps = d.gaps
            let due = model.state.items.filter { $0.isOpen && $0.parentId == nil && cal.isDate($0.due, inSameDayAs: day) }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !due.isEmpty { dueCard(due).padding(.horizontal, 16).padding(.top, 12) }
                        HStack(spacing: 0) {
                            Text("Planned").frame(maxWidth: .infinity)
                            Text("What happened").frame(maxWidth: .infinity)
                        }
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.leading, Self.gutter).padding(.trailing, 12).padding(.top, 12)
                        grid(rows: planned, actual: actual, gaps: gaps, worked: worked, span: span, now: now)
                            .padding(.top, 12)
                            .padding(.bottom, 24)
                    }
                }
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { pinch = $0.magnification }
                    .onEnded { v in
                        zoom = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, zoom * Double(v.magnification)))
                        pinch = 1
                    })
                .onAppear { scrollToStart(proxy, rows: rows, span: span, now: now) }
                .onChange(of: day) { _, _ in scrollToStart(proxy, rows: rows, span: span, now: now) }
            }
            .sheet(item: $editing) { EntrySheet(day: $0) }
            .sheet(isPresented: $sleepSettings) {
                NavigationStack {
                    SleepSettings().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sleepSettings = false } } }
                }
            }
            .confirmationDialog(filling.map { "\($0.start.hm) – \($0.end.hm)" } ?? "", isPresented: Binding(
                get: { filling != nil }, set: { if !$0 { filling = nil } }), titleVisibility: .visible) {
                if let g = filling {
                    ForEach(openTasks) { t in
                        Button(t.title) { model.logStretch(t, DateInterval(start: g.start, end: g.end)) }
                    }
                    ForEach(model.startButtons(now: now).row.prefix(6)) { b in
                        Button(b.title) { model.logStretch(b.title, DateInterval(start: g.start, end: g.end)) }
                    }
                }
            }
        }
    }

    /// Any open task can fill an untracked stretch, soonest due first.
    private var openTasks: [WorkItem] {
        model.state.items.filter { $0.isOpen && $0.parentId == nil }.sorted { $0.due < $1.due }
    }

    private func scrollToStart(_ proxy: ScrollViewProxy, rows: [DayEntry], span: DateInterval, now: Date) {
        let cal = Calendar.current
        let anchor = span.contains(now) ? now : (rows.map(\.start).filter { $0 >= span.start }.min() ?? span.start)
        let hour = max(0, cal.component(.hour, from: anchor) - 1)
        DispatchQueue.main.async { proxy.scrollTo(hour, anchor: .top) }
    }

    private func y(_ d: Date, _ span: DateInterval) -> CGFloat {
        CGFloat(min(max(d.timeIntervalSince(span.start), 0), span.duration) / 3600) * hourHeight
    }

    private func grid(rows: [DayEntry], actual: [LogSlice], gaps: [LogSlice], worked: Set<String>,
                      span: DateInterval, now: Date) -> some View {
        let hours = Int((span.duration / 3600).rounded())
        let planned = rows.filter { $0.end > span.start && $0.start < span.end && $0.end > $0.start }
        let lanes = Self.lanes(planned)
        return GeometryReader { geo in
            let width = max(0, (geo.size.width - Self.gutter) / 2)
            ZStack(alignment: .topLeading) {
                ForEach(0...hours, id: \.self) { h in
                    HStack(alignment: .center, spacing: 6) {
                        Text(label(h, span)).font(.caption2).foregroundStyle(.secondary)
                            .frame(width: Self.gutter - 10, alignment: .trailing)
                        Rectangle().fill(Color(.separator)).frame(height: 0.5)
                    }
                    .frame(height: 12)
                    .padding(.top, max(0, CGFloat(h) * hourHeight - 6))
                    .id(h)
                }
                ForEach(gaps, id: \.start) { g in
                    Button { filling = g } label: {
                        Text("\(minutesLabel(g.minutes)) untracked")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .frame(width: width, height: max(y(g.end, span) - y(g.start, span) - 2, 0), alignment: .topLeading)
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color(.systemGray3), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                    }
                    .buttonStyle(.plain)
                    .clipped()
                    .offset(x: Self.gutter + width, y: y(g.start, span) + 1)
                    .accessibilityLabel("\(minutesLabel(g.minutes)) untracked from \(g.start.hm). Fill in.")
                }
                ForEach(actual, id: \.start) { slice in
                    if let entry = slice.entry {
                        EntryBlock(entry: entry, now: now, height: max(y(slice.end, span) - y(slice.start, span) - 2, 0))
                            .frame(width: max(0, width - 2))
                            .offset(x: Self.gutter + width, y: y(slice.start, span) + 1)
                            .onTapGesture { editing = entry }
                            .contextMenu { menu(entry, span: span, now: now) }
                    }
                }
                ForEach(planned, id: \.id) { entry in
                    let top = y(entry.start, span)
                    let lane = lanes[entry.id] ?? (lane: 0, of: 1)
                    let laneWidth = width / CGFloat(max(1, lane.of))
                    EntryBlock(entry: entry, now: now, height: max(y(entry.end, span) - top - 2, 0),
                               worked: worked.contains(entry.id))
                        .frame(width: max(0, laneWidth - 2))
                        .offset(x: Self.gutter + laneWidth * CGFloat(lane.lane), y: top + 1)
                        .onTapGesture {
                            if entry.source == .plan && model.state.categories.isUnder(entry.category, CategoryTree.sleep) {
                                sleepSettings = true
                            } else {
                                editing = entry
                            }
                        }
                        .contextMenu { menu(entry, span: span, now: now) }
                }
                if span.contains(now) {
                    HStack(spacing: 0) {
                        Circle().fill(Color.red).frame(width: 9, height: 9)
                        Rectangle().fill(Color.red).frame(height: 1.5)
                    }
                    .offset(x: Self.gutter - 5, y: y(now, span) - 4.5)
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(height: CGFloat(hours) * hourHeight)
        .padding(.trailing, 12)
    }

    /// Planned blocks that overlap sit side by side at their real times: each one's lane and how many lanes its
    /// overlapping group needs.
    static func lanes(_ xs: [DayEntry]) -> [String: (lane: Int, of: Int)] {
        var out: [String: (lane: Int, of: Int)] = [:]
        var group: [(id: String, lane: Int)] = []
        var laneEnds: [Date] = []
        var groupEnd = Date.distantPast
        func flush() {
            for g in group { out[g.id] = (g.lane, laneEnds.count) }
            group = []
            laneEnds = []
        }
        for e in xs.sorted(by: { ($0.start, $1.end) < ($1.start, $0.end) }) {
            if e.start >= groupEnd { flush() }
            let lane = laneEnds.firstIndex { $0 <= e.start } ?? laneEnds.count
            if lane == laneEnds.count { laneEnds.append(e.end) } else { laneEnds[lane] = e.end }
            group.append((e.id, lane))
            groupEnd = max(groupEnd, e.end)
        }
        flush()
        return out
    }

    @ViewBuilder
    private func menu(_ d: DayEntry, span: DateInterval, now: Date) -> some View {
        if d.assumed && d.end <= now {
            Button("It Happened", systemImage: "checkmark") { model.confirm(d) }
            Button("Everything Until Here Happened", systemImage: "checkmark.circle") {
                model.confirmAll(in: DateInterval(start: span.start, end: d.end))
            }
        } else if d.isPlannedSession, let t = d.taskId, let item = model.state.items.first(where: { $0.id == t }) {
            Button("Start", systemImage: "play.fill") { model.startTask(item) }
        }
        Button("Edit", systemImage: "pencil") { editing = d }
        if d.end <= now && !d.running {
            Button("Didn't Happen", systemImage: "xmark", role: .destructive) { model.reject(d) }
        } else {
            Button("Remove", systemImage: "trash", role: .destructive) { model.remove(d) }
        }
    }

    private func label(_ h: Int, _ span: DateInterval) -> String {
        let d = span.start.addingTimeInterval(Double(h) * 3600)
        let hour = Calendar.current.component(.hour, from: d)
        if hour == 12 { return "Noon" }
        return d.formatted(.dateTime.hour())
    }

    private func dueCard(_ due: [WorkItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(due.enumerated()), id: \.element.id) { i, t in
                if i > 0 { Divider().padding(.leading, 52) }
                HStack(spacing: 12) {
                    IconTile(symbol: "flag.fill", color: .orange)
                    Text("\(t.title) Due").lineLimit(1)
                    Spacer()
                    Text(t.due.hm).monospacedDigit().foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).frame(minHeight: 46)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// One block on the day grid: a tinted card with a colour bar, like a Calendar event.
struct EntryBlock: View {
    @Environment(AppModel.self) private var model
    let entry: DayEntry
    let now: Date
    let height: CGFloat
    var worked = false

    var body: some View {
        let tree = model.state.categories
        let task = entry.taskId.flatMap { id in model.state.items.first { $0.id == id } }
        // Task time looks like the task does in Tasks (its colour), not like its category.
        let colour = task.map { Theme.color(for: $0, in: model.state) } ?? Theme.color(category: entry.category, tree: tree)
        let planned = !worked && (entry.isPlannedSession || (entry.source == .plan && entry.start > now))
        let pale = entry.assumed && entry.end <= now
        let title = entry.title
        HStack(spacing: 0) {
            Rectangle().fill(colour).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                if height < 36 {
                    Text(title).font(.caption.weight(.semibold)) + Text(" · \(detail)").font(.caption)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title).font(.subheadline.weight(.semibold))
                        Spacer(minLength: 4)
                        if entry.running {
                            Text(timerInterval: entry.start...Date.distantFuture, countsDown: false)
                                .font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(colour)
                        }
                    }
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, height < 36 ? 2 : 4)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(height: height, alignment: .top)
        .background {
            if planned {
                Theme.card
            } else {
                colour.opacity(pale ? 0.10 : 0.2)
            }
        }
        .overlay {
            if planned {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(colour, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(entry.start.hm) to \(entry.end.hm), \(detail)")
        .accessibilityHint(pale ? "Assumed. Touch and hold to say if it happened." : "")
    }

    private var detail: String {
        var parts: [String] = []
        if entry.running { parts.append("Now") }
        else if worked { parts.append("Tracked") }
        else if entry.isPlannedSession { parts.append(entry.end < now ? "Not started" : "\(minutesLabel(entry.minutes)) planned") }
        else if entry.mark == .confirmed { parts.append(minutesLabel(entry.minutes)) }
        else if entry.assumed && entry.end <= now { parts.append("Assumed") }
        else if entry.source == .plan { parts.append("Planned") }
        else { parts.append(minutesLabel(entry.minutes)) }
        if let p = model.placeName(entry.entry.placeId) { parts.append(p) }
        return parts.joined(separator: " · ")
    }
}
