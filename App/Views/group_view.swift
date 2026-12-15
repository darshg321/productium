import SwiftUI
import ProductiumCore

struct GroupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var groupId: String?
    @State private var board: (groupId: String, value: GroupActivityBoard)?
    @State private var activityUnavailable = false
    @State private var adding = false
    @State private var confirmLeave = false
    @State private var day = Calendar.current.startOfDay(for: Date())
    static let daysBack = 13

    /// In a sheet (from Today) it has its own navigation and Done; pushed from Review it has neither.
    var inSheet = true

    var body: some View {
        if inSheet {
            NavigationStack {
                content.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
        } else {
            content
        }
    }

    private var content: some View {
        let groups = model.state.leaderboard.groups
        let group = groups.first { $0.id == groupId } ?? groups.first
        return VStack(spacing: 0) {
            if let g = group {
                VStack(alignment: .leading, spacing: 12) {
                    groupHeader(g, groups: groups)
                    dayBar
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
                TabView(selection: $day) {
                    ForEach(days, id: \.self) { d in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                quest(g)
                                if d == day, model.cal.isDateInToday(d) { GroupGameCard(group: g, board: board?.groupId == g.id ? board?.value : nil) }
                                members(g, on: d)
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                            .padding(.bottom, 24)
                        }
                        .refreshable {
                            await model.refreshLeaderboards(force: true)
                            await refresh(g)
                        }
                        .tag(d)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            } else {
                ScrollView {
                    TitledCard("Groups") {
                        Text("See each other's schedules, planned and actual, and pick one task a day for each other. Finished picks fill the group's weekly quest.")
                        Button("Start or Join a Group") { adding = true }.buttonStyle(.borderedProminent)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
            }
        }
        .background(Theme.background)
        .navigationTitle("Group")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(group?.id ?? "")|\(day.timeIntervalSince1970)") {
            board = nil
            activityUnavailable = false
            guard let group else { return }
            model.queueGroupActivity()
            await model.refreshLeaderboards()
            guard isToday else { await refresh(group); return }
            while !Task.isCancelled {
                await refresh(group)
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                model.queueGroupActivity()
            }
        }
        .onChange(of: model.pendingInvite, initial: true) { _, invite in
            if invite != nil { adding = true }
        }
        .sheet(isPresented: $adding, onDismiss: { model.pendingInvite = nil }) { JoinLeaderboardSheet() }
    }

    /// The days you can swipe through, oldest first.
    private var days: [Date] {
        let cal = model.cal
        let today = cal.startOfDay(for: Date())
        return (0...Self.daysBack).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
    }

    @ViewBuilder private func members(_ g: BoardGroup, on d: Date) -> some View {
        if d == day, let board, board.groupId == g.id {
            let members = board.value.members
            if members.isEmpty {
                Text("No members yet.").foregroundStyle(.secondary)
            }
            ForEach(members.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { member in
                GroupMemberCard(member: member, isYou: member.id == g.memberId, live: isToday, groupId: g.id)
            }
        } else if d == day && activityUnavailable {
            Text("Group activity is unavailable. Pull to refresh or try again later.").foregroundStyle(.secondary)
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
        }
    }

    private var isToday: Bool { model.cal.isDateInToday(day) }

    private var dayBar: some View {
        let cal = model.cal
        let oldest = cal.date(byAdding: .day, value: -Self.daysBack, to: cal.startOfDay(for: Date())) ?? day
        return HStack {
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .disabled(day <= oldest).accessibilityLabel("Previous day")
            Spacer()
            Text(Theme.dayTitle(day, calendar: cal))
                .font(.subheadline.weight(.semibold))
            Spacer()
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .disabled(isToday).accessibilityLabel("Next day")
        }
        .buttonStyle(.borderless)
    }

    private func step(_ days: Int) {
        let cal = model.cal
        let today = cal.startOfDay(for: Date())
        guard let new = cal.date(byAdding: .day, value: days, to: day), new <= today,
              new >= cal.date(byAdding: .day, value: -Self.daysBack, to: today) ?? new else { return }
        day = new
    }

    private func refresh(_ group: BoardGroup) async {
        let noon = model.cal.date(byAdding: .hour, value: 12, to: day)
        let fetched = try? await LeaderboardClient.activity(group, at: isToday ? nil : noon)
        guard !Task.isCancelled else { return }
        let groups = model.state.leaderboard.groups
        guard (groups.first { $0.id == groupId } ?? groups.first)?.id == group.id else { return }
        board = fetched.map { (group.id, $0) }
        activityUnavailable = fetched == nil
        if isToday, let fetched { model.noteGroupBoard(fetched, for: group) }
    }

    private func groupHeader(_ g: BoardGroup, groups: [BoardGroup]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(g.name).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                if let url = Leaderboard.invite(g, scheme: AppInfo.scheme) {
                    ShareLink(item: url, message: Text("Join \(g.name) on Productium")) {
                        Label("Invite", systemImage: "person.badge.plus")
                    }
                }
                Spacer(minLength: 0)
                Menu {
                    if groups.count > 1 {
                        Picker("Switch Group", selection: Binding(get: { g.id }, set: { groupId = $0 })) {
                            ForEach(groups) { Text($0.name).tag($0.id) }
                        }
                    }
                    Button("Start or Join a Group", systemImage: "plus") { adding = true }
                    Button("Leave \(g.name)", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { confirmLeave = true }
                } label: {
                    Label("Group options", systemImage: "ellipsis.circle").labelStyle(.iconOnly).font(.title3)
                }
                .disabled(model.leavingGroup != nil)
            }
            .font(.subheadline)
        }
        .confirmationDialog("Leave \(g.name)? Your activity and work totals will be removed from the group.",
                            isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) { Task { await model.leaveLeaderboard(g.id) } }
        }
    }

    /// One shared quest instead of a ranking: this week's picks, done together.
    @ViewBuilder private func quest(_ group: BoardGroup) -> some View {
        let q = model.groupQuests[group.id] ?? GroupQuest(done: 0, picked: 0)
        TitledCard("Group Quest", detail: "This week") {
            if q.picked == 0 {
                Text("Pick a task for someone today. Each one finished counts for everyone.").foregroundStyle(.secondary)
            } else {
                Text("\(q.done) of \(q.picked) picked tasks done").font(.headline)
                ProgressView(value: Double(q.done), total: Double(max(1, q.picked))).tint(.green)
            }
        }
    }
}

private struct GroupMemberCard: View {
    @Environment(AppModel.self) private var model
    let member: GroupActivityBoard.Member
    let isYou: Bool
    /// Today's live card; false for a past day (its last post, nothing running).
    var live = true
    var groupId: String = ""
    @State private var showingSchedule = false
    @State private var picking = false
    @State private var nudging = false
    @State private var nudge = ""

    var body: some View {
        TitledCard(isYou ? "\(member.name) (you)" : member.name) {
            if let activity = member.activity, !live || time(activity.dayEnd) > Date() {
                // v2.0 §5.10: budget progress, level and whether they closed the day.
                let p = activity.progress
                HStack(spacing: 12) {
                    RingArc(progress: p.share == 0 ? 0 : min(1, Double(p.done) / Double(p.share)), color: RingStyle.work, lineWidth: 6)
                        .frame(width: 56, height: 56)
                    VStack(spacing: 3) {
                        stat("Budget", p.budgetLine, RingStyle.work)
                        stat("Level", p.levelLine, .primary)
                        stat("Closed", p.closedToday(Date(), calendar: model.cal) ? "Today" : "\(p.streak) in a row", .primary)
                        if !isYou { stat("Both Lit", "\(model.sharedStreak(with: member)) in a row", .green) }
                    }
                }
                // v2.1 §6.4: the weekly recap: this week's hours, sleep streak, season against last, commitments.
                VStack(spacing: 3) {
                    if let w = p.weekMinutes { stat("This Week", Levels.hours(w), .primary) }
                    if let s = p.sleepStreak, s > 0 { stat("Sleep", "\(s) nights on target", .indigo) }
                    if let s = p.seasonXP { stat("Season", "\(s) XP" + (p.lastSeasonXP.map { " · last \($0)" } ?? ""), .purple) }
                    ForEach(p.commitments ?? [], id: \.text) { c in
                        stat(c.kept == true ? "Kept" : c.kept == false ? "Missed" : "Committed", c.text, c.kept == true ? .green : .secondary)
                    }
                }
                if live, let current = activity.current {
                    activityRow(current, label: "Tracking", subtitle: "Since \(time(current.start).hm)")
                }
                if let last = activity.last {
                    activityRow(last, label: "Last", subtitle: span(last))
                }
                if live, let updated = activity.updatedAt {
                    Text("Updated \(time(updated).formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !activity.schedule.isEmpty || !activity.planned.isEmpty {
                    Button { showingSchedule = true } label: {
                        Label(live ? "View Today’s Schedule" : "View Schedule", systemImage: "calendar")
                    }
                    .sheet(isPresented: $showingSchedule) {
                        GroupScheduleSheet(name: member.name, activity: activity)
                    }
                }
            } else {
                Text(live ? "No activity shared today yet." : "Nothing shared that day.").foregroundStyle(.secondary)
            }
            if live {
                if let pick = GroupQuest.today(member, now: Date(), calendar: model.cal) {
                    Label("\(isYou ? "Your" : "Today's") pick: \(pick.title) · from \(pick.byName)",
                          systemImage: pick.done ? "checkmark.circle.fill" : "flag")
                        .font(.subheadline).foregroundStyle(pick.done ? .green : .primary)
                } else if !isYou {
                    Button("Pick Their Task for Today", systemImage: "flag") { picking = true }
                }
                if !isYou {
                    Button("Nudge", systemImage: "hand.wave") { nudging = true }
                    Toggle("Mute Their Nudges", isOn: Binding(get: { model.isMuted(member.id) }, set: { model.setMuted(member.id, $0) }))
                        .font(.subheadline)
                }
            }
        }
        .alert("Nudge \(member.name)", isPresented: $nudging) {
            TextField("A line for them", text: $nudge)
            Button("Send") {
                let line = nudge
                nudge = ""
                Task { _ = await model.sendNudge(line, to: member.id, in: groupId) }
            }
            Button("Cancel", role: .cancel) { nudge = "" }
        } message: {
            Text("They get a notification with your name and this line. \(GroupNudges.perDay) a day.")
        }
        .sheet(isPresented: $picking) {
            GroupPickSheet(name: member.name, options: Array(Set((member.activity?.planned ?? []).map(\.title))).sorted()) { title in
                await model.pickTask(title, for: member.id, in: groupId)
            }
        }
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).monospacedDigit().foregroundStyle(color)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private func activityRow(_ block: GroupActivity.Block, label: String?, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.map { "\($0): \(block.title)" } ?? block.title).font(.subheadline.weight(.semibold))
            Text("\(block.category) · \(subtitle)").font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func time(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }

    private func span(_ block: GroupActivity.Block) -> String {
        let start = time(block.start).hm
        guard let end = block.end else { return start }
        return "\(start)–\(time(end).hm)"
    }
}

private struct GroupScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let activity: GroupActivity

    var body: some View {
        NavigationStack {
            ScrollView {
                GroupDayGrid(activity: activity).padding(12)
            }
            .background(Theme.background)
            .navigationTitle("\(name)’s Schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct GroupDayGrid: View {
    @Environment(AppModel.self) private var model
    let activity: GroupActivity
    @State private var selected: GroupActivity.Block?
    static let hourHeight: CGFloat = 56, gutter: CGFloat = 44

    var body: some View {
        let now = Int(Date().timeIntervalSince1970)
        let posted = activity.updatedAt ?? min(now, activity.dayEnd)
        let planned = activity.planned
        let plannedKeys = Set(planned.map { "\($0.title)|\($0.start)|\($0.end ?? 0)" })
        var happened = activity.schedule.filter { ($0.end ?? posted) <= posted
            && !plannedKeys.contains("\($0.title)|\($0.start)|\($0.end ?? 0)") }
        let activeEnd = now < activity.dayEnd ? now : min(posted, activity.dayEnd)
        if let c = activity.current, c.start < activeEnd {
            happened.append(GroupActivity.Block(title: c.title, category: c.category, start: c.start, end: activeEnd))
        }
        let all = planned + happened
        let first = (all.map(\.start).min() ?? activity.dayStart) / 3600 * 3600
        let last = min(activity.dayEnd, ((all.compactMap(\.end).max() ?? now) + 3599) / 3600 * 3600)
        let start = max(activity.dayStart, min(first, last - 6 * 3600))
        let from = time(start)
        let span = DateInterval(start: from, end: max(time(last), from.addingTimeInterval(3600)))
        return DayGrid(span: span, now: time(now), hourHeight: Self.hourHeight, gutter: Self.gutter, spacing: 6) { grid in
            ForEach(Array(planned.enumerated()), id: \.offset) { _, b in
                block(b, actual: false, grid: grid)
            }
            ForEach(Array(happened.enumerated()), id: \.offset) { _, b in
                block(b, actual: true, grid: grid)
            }
        }
        .alert(selected?.title ?? "Activity", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
               presenting: selected) { _ in
            Button("Done", role: .cancel) {}
        } message: { block in
            let start = time(block.start).hm
            let end = block.end.map { time($0).hm }
            Text("\(block.category) · \(end.map { "\(start)–\($0)" } ?? start)")
        }
    }

    private func time(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }

    private func block(_ b: GroupActivity.Block, actual: Bool, grid: DayGridLayout) -> some View {
        let tree = model.state.categories
        let colour = tree.nodes.first { $0.name == b.category }.map { Theme.color(category: $0.id, tree: tree) } ?? .gray
        let start = time(b.start), end = time(b.end ?? b.start)
        let height = grid.height(start, end)
        return HStack(spacing: 0) {
            Rectangle().fill(colour).frame(width: 3)
            Text(b.title).font(.caption2.weight(.semibold)).lineLimit(height < 24 ? 1 : 2)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(width: max(0, grid.width - 2), height: height, alignment: .top)
        .background(actual ? colour.opacity(0.2) : Theme.card)
        .overlay {
            if !actual {
                RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(colour, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(b.title), \(b.category)")
        .accessibilityAddTraits(.isButton)
        .contentShape(Rectangle())
        .onTapGesture { selected = b }
        .offset(x: grid.x(actual), y: grid.y(start) + 1)
    }
}

struct JoinLeaderboardSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var groupName = ""
    @State private var link = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Your name", text: $name).textContentType(.nickname)
                } header: { Text("Shown to your friends") } footer: {
                    Text("Everyone in a group sees each other's full schedules, planned and what actually happened, plus work totals and what's running now. Raw signals (location, motion, phone use), mood and your Whiteboard stay private. Each day another member can pick one of your tasks; it counts for the group's quest once you finish it. Leave the group to stop sharing.")
                }
                if model.pendingInvite == nil {
                    Section {
                        TextField("Paste an invite link", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Join") { run { await model.joinLeaderboard(link) } }
                            .disabled(link.isEmpty || name.trimmed.isEmpty)
                    } header: { Text("Join") }
                    Section {
                        TextField("Group name", text: $groupName)
                        Button("Start Group") { run { await model.createLeaderboard(named: groupName.trimmed) != nil } }
                            .disabled(groupName.trimmed.isEmpty || name.trimmed.isEmpty)
                    } header: { Text("Start a new group") } footer: {
                        Text("You'll get a link to send. Anyone with it can join and see the group’s activity.")
                    }
                } else {
                    Button("Join") { run { await model.joinLeaderboard(model.pendingInvite ?? "") } }
                        .disabled(name.trimmed.isEmpty)
                }
            }
            .disabled(working)
            .interactiveDismissDisabled(working)
            .navigationTitle("Groups")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.pendingInvite = nil; dismiss() } } }
            .onAppear { name = model.state.leaderboard.displayName }
        }
    }

    private func run(_ action: @escaping () async -> Bool) {
        model.state.leaderboard.displayName = String(name.trimmed.prefix(40))
        working = true
        Task {
            let ok = await action()
            working = false
            if ok { dismiss() }
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

private struct GroupPickSheet: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let options: [String]
    let send: (String) async -> Bool
    @State private var title = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                if !options.isEmpty {
                    Section("On \(name)'s Schedule Today") {
                        ForEach(options, id: \.self) { o in Button(o) { submit(o) } }
                    }
                }
                Section {
                    TextField("A task", text: $title)
                    Button("Pick") { submit(title) }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text("It becomes a real item at the top of \(name)'s queue today, worth a small bonus when it's done.")
                }
            }
            .disabled(working)
            .navigationTitle("Pick for \(name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit(_ t: String) {
        working = true
        Task {
            let ok = await send(t)
            working = false
            if ok { dismiss() }
        }
    }
}
