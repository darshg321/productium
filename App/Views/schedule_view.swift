import SwiftUI
import ProductiumCore

/// One screen, no modes: a week strip on top and the selected day on an hour grid below.
struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var page: Date? = Calendar.current.startOfDay(for: Date())
    @State private var weekStart = ScheduleView.week(of: Date())
    private let today = Calendar.current.startOfDay(for: Date())

    private var day: Date { page ?? today }

    private var pages: [Date] {
        let cal = model.cal
        let first = min(model.trackingStart, day, today)
        let start = cal.startOfDay(for: first)
        let end = max(day, today)
        let count = (cal.dateComponents([.day], from: start, to: end).day ?? 0) + 90
        return (-7...count).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    static func week(of d: Date, cal: Calendar = .current) -> Date {
        cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStrip(selected: selected, weekStart: $weekStart)
                Divider()
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(pages, id: \.self) { date in
                            DayEntryList(day: date).containerRelativeFrame(.horizontal)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $page)
                .onChange(of: page) { _, date in
                    if let date { weekStart = ScheduleView.week(of: date, cal: model.cal) }
                }
            }
            .background(Theme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.cal.isDateInToday(day) || weekStart != ScheduleView.week(of: Date(), cal: model.cal) {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Today") { go(to: Date()) }
                    }
                }
            }
        }
    }

    private var selected: Binding<Date> { Binding(get: { day }, set: { go(to: $0) }) }

    private func go(to date: Date) {
        let new = model.cal.startOfDay(for: date)
        weekStart = ScheduleView.week(of: new, cal: model.cal)
        withAnimation(.snappy) { page = new }
    }

    private var title: String { Theme.dayTitle(day, calendar: model.cal) }
}

struct WeekStrip: View {
    @Environment(AppModel.self) private var model
    @Binding var selected: Date
    @Binding var weekStart: Date

    var body: some View {
        let cal = model.cal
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
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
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
        !model.state.openTasksDue(on: d, calendar: model.cal).isEmpty
    }

    /// Day 1 / Day 2 of a rotating timetable.
    private func rotation(_ d: Date) -> Int? {
        Rotation.day(d, entries: model.state.entries, tree: model.state.categories, book: model.state.dayRules, calendar: model.cal)
    }

    /// A week back or forward opens that week's first day.
    private func shift(_ weeks: Int) {
        let cal = model.cal
        withAnimation(.snappy) {
            weekStart = cal.date(byAdding: .weekOfYear, value: weeks, to: weekStart) ?? weekStart
            selected = weekStart
        }
    }
}


// MARK: - The day as Calendar draws it, blocks to scale on an hour grid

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
        let slices = state.past(in: span, now: now, calendar: cal)
        var youByTask: [UUID: [LogSlice]] = [:]
        for s in slices { if let t = s.entry?.taskId, s.entry?.source == .you { youByTask[t, default: []].append(s) } }
        worked = Set(planned.filter { p in
            guard let task = p.taskId else { return false }
            return youByTask[task]?.contains { $0.start < p.end && $0.end > p.start } ?? false
        }.map(\.id))
        self.planned = planned
        // Everything that happened is on the right, planned things that happened too.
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
    @State private var moving: (id: String, minutes: Int)?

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
            let cal = model.cal
            let span = Days.dayInterval(day, cal)
            // Worked out once per minute and log change, not on every redraw (pinching redraws each frame).
            let d = model.memo("scheduleDay-\(Int(span.start.timeIntervalSince1970))", now: now) {
                ScheduleDayData(model.state, span: span, now: now, calendar: cal)
            }
            let rows = d.rows, planned = d.planned, worked = d.worked, actual = d.actual, gaps = d.gaps
            let due = model.state.openTasksDue(on: day, calendar: cal)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !due.isEmpty { dueCard(due).padding(.horizontal, 16).padding(.top, 12) }
                        if let budget = model.state.plan.budget(on: day, calendar: cal), !budget.queue.isEmpty {
                            queueCard(budget, today: cal.isDate(day, inSameDayAs: now), now: now).padding(.horizontal, 16).padding(.top, 12)
                        }
                        grid(rows: planned, actual: actual, gaps: gaps, worked: worked, span: span, now: now)
                            .padding(.trailing, 12).padding(.top, 12).padding(.bottom, 24)
                    }
                }
                // Opens near the current hour (or the day's first entry): set as the scroll view's starting point, since
                // scrollTo from a page of the paging row never moved it on CI.
                .defaultScrollAnchor(UnitPoint(x: 0.5, y: Double(startHour(rows: rows, span: span, now: now)) / 24))
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { pinch = $0.magnification }
                    .onEnded { v in
                        zoom = min(Self.zoomRange.upperBound, max(Self.zoomRange.lowerBound, zoom * Double(v.magnification)))
                        pinch = 1
                    })
                // A page in the paging row appears before it's laid out, so scrolling on appear did nothing: scroll once
                // it has settled, and again a moment later in case the row was still paging to it.
                .task(id: span.start) {
                    for wait in [80, 400] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        scrollToStart(proxy, rows: rows, span: span, now: Date())
                    }
                }
            }
            .sheet(item: $editing) { EntrySheet(day: $0) }
            .sheet(isPresented: $sleepSettings) {
                NavigationStack {
                    SleepSettings().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sleepSettings = false } } }
                }
            }
            .sheet(isPresented: Binding(get: { filling != nil }, set: { if !$0 { filling = nil } })) {
                if let g = filling { GapActivityPicker(window: DateInterval(start: g.start, end: g.end)) }
            }
        }
    }

    private func scrollToStart(_ proxy: ScrollViewProxy, rows: [DayEntry], span: DateInterval, now: Date) {
        proxy.scrollTo(startHour(rows: rows, span: span, now: now), anchor: .top)
    }

    /// An hour before now on today, else an hour before the day's first entry.
    private func startHour(rows: [DayEntry], span: DateInterval, now: Date) -> Int {
        let anchor = span.contains(now) ? now : (rows.map(\.start).filter { $0 >= span.start }.min() ?? span.start)
        return max(0, model.cal.component(.hour, from: anchor) - 1)
    }

    private func grid(rows: [DayEntry], actual: [LogSlice], gaps: [LogSlice], worked: Set<String>,
                      span: DateInterval, now: Date) -> some View {
        let planned = rows.filter { $0.end > span.start && $0.start < span.end && $0.end > $0.start }
        let lanes = DayGridLayout.lanes(planned, start: \.start, end: \.end)
        let merged = Dictionary(uniqueKeysWithValues: actual.compactMap { slice -> (Date, String)? in
            guard let happened = slice.entry,
                  let match = planned.first(where: {
                      lanes[$0.id]?.of == 1 && max($0.start, span.start) == slice.start && min($0.end, span.end) == slice.end
                          && ($0.id == happened.id
                              || ($0.taskId != nil && $0.taskId == happened.taskId)
                              || ($0.category == happened.category && $0.title.plainKey == happened.title.plainKey))
                  }) else { return nil }
            return (slice.start, match.id)
        })
        let mergedIDs = Set(merged.values)
        return DayGrid(span: span, now: now, hourHeight: hourHeight, gutter: Self.gutter) { grid in
            ForEach(gaps, id: \.start) { g in
                Button { filling = g } label: {
                    Text("\(minutesLabel(g.minutes)) untracked")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .frame(width: grid.width, height: grid.height(g.start, g.end), alignment: .topLeading)
                        .contentShape(Rectangle())
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color(.systemGray3), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                }
                .buttonStyle(.plain)
                .clipped()
                .offset(x: grid.x(true), y: grid.y(g.start) + 1)
                .accessibilityLabel("\(minutesLabel(g.minutes)) untracked from \(g.start.hm). Fill in.")
            }
            ForEach(actual, id: \.start) { slice in
                if let entry = slice.entry {
                    let joined = merged[slice.start] != nil
                    EntryBlock(entry: entry, now: now, height: grid.height(slice.start, slice.end), worked: joined)
                        .frame(width: max(0, grid.width * (joined ? 2 : 1) - 2))
                        .offset(x: grid.x(!joined), y: grid.y(slice.start) + 1)
                        .onTapGesture { editing = entry }
                        .contextMenu { menu(entry, span: span, now: now) }
                }
            }
            ForEach(planned.filter { !mergedIDs.contains($0.id) }, id: \.id) { entry in
                let minutes = moving?.id == entry.id ? moving?.minutes ?? 0 : 0
                let top = grid.y(entry.start.addingTimeInterval(Double(minutes) * 60))
                let lane = lanes[entry.id] ?? (lane: 0, of: 1)
                let laneWidth = grid.width / CGFloat(max(1, lane.of))
                let height = grid.height(entry.start, entry.end)
                EntryBlock(entry: entry, now: now, height: height, worked: worked.contains(entry.id))
                    .frame(width: max(0, laneWidth - 2))
                    .overlay(alignment: .topTrailing) {
                        if entry.isPlannedSession, entry.start > now, height >= 18 {
                            Image(systemName: "line.3.horizontal")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6).frame(height: min(28, height))
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .contentShape(Rectangle())
                                .gesture(moveGesture(entry, grid: grid))
                                .accessibilityLabel("Drag to reschedule")
                        }
                    }
                    .offset(x: grid.x(false) + laneWidth * CGFloat(lane.lane), y: top + 1)
                    .zIndex(minutes == 0 ? 0 : 1)
                    .onTapGesture {
                        if entry.source == .plan && model.state.categories.isUnder(entry.category, CategoryTree.sleep) {
                            sleepSettings = true
                        } else {
                            editing = entry
                        }
                    }
                    .contextMenu { menu(entry, span: span, now: now) }
            }
        }
    }

    private func moveGesture(_ entry: DayEntry, grid: DayGridLayout) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                let minutes = Int((value.translation.height / grid.hourHeight * 12).rounded()) * 5
                moving = (entry.id, minutes)
            }
            .onEnded { _ in
                guard let move = moving, move.id == entry.id else { return }
                moving = nil
                guard move.minutes != 0 else { return }
                model.movePlannedSession(entry, by: move.minutes, within: grid.span)
            }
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

    /// v2.0 §5.4 #3: the day's work is a queue beside the grid, not blocks on it: minutes and an order, and for
    /// today a forecast of when it would be done, labelled as one.
    private func queueCard(_ budget: DayBudget, today: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Queue").font(.subheadline.weight(.semibold))
                Spacer()
                Text(minutesLabel(today ? budget.left : budget.share) + (today ? " left" : "")).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            ForEach(budget.queue) { q in
                Divider().padding(.leading, 14)
                HStack(spacing: 12) {
                    Text(q.title).lineLimit(1)
                    Spacer()
                    Text(minutesLabel(q.minutes)).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.subheadline).padding(.horizontal, 14).frame(minHeight: 38)
            }
            if today, let forecast = model.standing(now: now).forecast(model.cal) {
                Divider().padding(.leading, 14)
                Text("\(forecast) (a forecast, in any order)").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).frame(minHeight: 34)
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
