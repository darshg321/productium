import SwiftUI
import ProductiumCore

struct GroupView: View {
    @Environment(AppModel.self) private var model
    @State private var groupId: String?
    @State private var board: (groupId: String, value: GroupActivityBoard)?
    @State private var activityUnavailable = false
    @State private var adding = false
    @State private var confirmLeave = false
    /// v1.7.6: the day shown (today, or one of the last two weeks), and which way the last change went.
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var forward = true
    static let daysBack = 13

    var body: some View {
        let groups = model.state.leaderboard.groups
        let group = groups.first { $0.id == groupId } ?? groups.first
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let g = group {
                        groupHeader(g, groups: groups)
                        dayBar
                        VStack(alignment: .leading, spacing: 20) {
                            if let board, board.groupId == g.id {
                                let members = board.value.members
                                if members.isEmpty {
                                    Text("No members yet.").foregroundStyle(.secondary)
                                }
                                ForEach(members.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { member in
                                    GroupMemberCard(member: member, isYou: member.id == g.memberId, live: isToday)
                                }
                            } else if activityUnavailable {
                                Text("Group activity is unavailable. Pull to refresh or try again later.").foregroundStyle(.secondary)
                            } else {
                                ProgressView().frame(maxWidth: .infinity)
                            }
                        }
                        .id(day)
                        .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading),
                                                removal: .move(edge: forward ? .leading : .trailing)))
                        scores(g)
                    } else {
                        TitledCard("Groups") {
                            Text("See your friends’ rings, current activity and schedules in one place.")
                            Button("Start or Join a Group") { adding = true }.buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
            .clipped()
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { v in
                let w = v.translation.width
                guard abs(w) > 80, abs(w) > abs(v.translation.height) * 2 else { return }
                step(w < 0 ? 1 : -1)
            })
            .background(Theme.background)
            .navigationTitle("Group")
            .refreshable {
                if let group {
                    await model.refreshLeaderboards(force: true)
                    await refresh(group)
                }
            }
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
    }

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    /// Back two weeks, forward to today, a day at a time; the cards slide in from that side.
    private var dayBar: some View {
        let cal = Calendar.current
        let oldest = cal.date(byAdding: .day, value: -Self.daysBack, to: cal.startOfDay(for: Date())) ?? day
        return HStack {
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .disabled(day <= oldest).accessibilityLabel("Previous day")
            Spacer()
            Text(cal.isDateInToday(day) ? "Today" : cal.isDateInYesterday(day) ? "Yesterday"
                 : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(.subheadline.weight(.semibold))
            Spacer()
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .disabled(isToday).accessibilityLabel("Next day")
        }
        .buttonStyle(.borderless)
    }

    private func step(_ days: Int) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let new = cal.date(byAdding: .day, value: days, to: day), new <= today,
              new >= cal.date(byAdding: .day, value: -Self.daysBack, to: today) ?? new else { return }
        forward = days > 0
        DispatchQueue.main.async { withAnimation(.snappy) { day = new } }
    }

    private func refresh(_ group: BoardGroup) async {
        let noon = Calendar.current.date(byAdding: .hour, value: 12, to: day)
        let fetched = try? await LeaderboardClient.activity(group, at: isToday ? nil : noon)
        guard !Task.isCancelled else { return }
        let groups = model.state.leaderboard.groups
        guard (groups.first { $0.id == groupId } ?? groups.first)?.id == group.id else { return }
        board = fetched.map { (group.id, $0) }
        activityUnavailable = fetched == nil
    }

    private func groupHeader(_ g: BoardGroup, groups: [BoardGroup]) -> some View {
        HStack(spacing: 14) {
            if groups.count > 1 {
                Picker("Group", selection: Binding(get: { g.id }, set: { groupId = $0 })) {
                    ForEach(groups) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.menu)
            } else {
                Text(g.name).font(.headline)
            }
            Spacer()
            if let url = Leaderboard.invite(g, scheme: AppInfo.scheme) {
                ShareLink(item: url, message: Text("Join \(g.name) on Productium")) {
                    Label("Invite", systemImage: "person.badge.plus")
                }
            }
            Menu {
                Button("Start or Join a Group", systemImage: "plus") { adding = true }
                Button("Leave \(g.name)", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { confirmLeave = true }
            } label: {
                Label("Group options", systemImage: "ellipsis.circle").labelStyle(.iconOnly).font(.title3)
            }
            .disabled(model.leavingGroup != nil)
        }
        .confirmationDialog("Leave \(g.name)? Your activity and scores will be removed from the group.",
                            isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) { Task { await model.leaveLeaderboard(g.id) } }
        }
    }

    private func scores(_ group: BoardGroup) -> some View {
        let rows = model.state.leaderboard.boards[group.id].map {
            Leaderboard.rows($0, metric: .score, you: group.memberId, today: Date(), calendar: .current)
        } ?? []
        return TitledCard("Leaderboard", detail: "7-day average") {
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    Text(row.rank > 0 ? "\(row.rank)" : "–").monospacedDigit().frame(width: 22)
                    Text(row.isYou ? "\(row.name) (you)" : row.name)
                    Spacer()
                    Text(row.label).fontWeight(.semibold).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            if rows.isEmpty { Text("No scores yet.").foregroundStyle(.secondary) }
        }
    }
}

private struct GroupMemberCard: View {
    let member: GroupActivityBoard.Member
    let isYou: Bool
    /// Today's live card; false for a past day (its last post, nothing running).
    var live = true

    var body: some View {
        TitledCard(isYou ? "\(member.name) (you)" : member.name) {
            if let activity = member.activity, !live || time(activity.dayEnd) > Date() {
                HStack(spacing: 16) {
                    ActivityRings(rings: activity.rings, lineWidth: 7).frame(width: 72, height: 72)
                    RingLegendRows(rings: activity.rings)
                    Spacer(minLength: 0)
                }
                if live, let current = activity.current {
                    activityRow(current, label: "Tracking", subtitle: "Since \(time(current.start).formatted(date: .omitted, time: .shortened))")
                }
                if let last = activity.last {
                    activityRow(last, label: "Last", subtitle: span(last))
                }
                if live, let updated = activity.updatedAt {
                    Text("Updated \(time(updated).formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !activity.schedule.isEmpty || !(activity.planned ?? []).isEmpty {
                    DisclosureGroup(live ? "Today’s Schedule" : "Schedule") {
                        GroupDayGrid(activity: activity).padding(.top, 8)
                    }
                }
            } else {
                Text(live ? "No activity shared today yet." : "Nothing shared that day.").foregroundStyle(.secondary)
            }
        }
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
        let start = time(block.start).formatted(date: .omitted, time: .shortened)
        guard let end = block.end else { return start }
        return "\(start)–\(time(end).formatted(date: .omitted, time: .shortened))"
    }
}

/// A member's day drawn like Schedule: Planned on the left, what happened on the right, to scale.
private struct GroupDayGrid: View {
    @Environment(AppModel.self) private var model
    let activity: GroupActivity
    static let hourHeight: CGFloat = 44, gutter: CGFloat = 44

    var body: some View {
        let now = Int(Date().timeIntervalSince1970)
        let planned = activity.planned ?? activity.schedule.filter { $0.start >= (activity.updatedAt ?? now) }
        let plannedKeys = Set(planned.map { "\($0.title)|\($0.start)|\($0.end ?? 0)" })
        var happened = activity.schedule.filter { ($0.end ?? now) <= (activity.updatedAt ?? now)
            && !plannedKeys.contains("\($0.title)|\($0.start)|\($0.end ?? 0)") }
        if let c = activity.current { happened.append(GroupActivity.Block(title: c.title, category: c.category, start: c.start, end: now)) }
        let all = planned + happened
        let first = (all.map(\.start).min() ?? activity.dayStart) / 3600 * 3600
        let last = min(activity.dayEnd, ((all.compactMap(\.end).max() ?? now) + 3599) / 3600 * 3600)
        let start = max(activity.dayStart, min(first, last - 6 * 3600))
        let hours = max(1, (last - start) / 3600)
        return VStack(spacing: 6) {
            HStack(spacing: 0) {
                Text("Planned").frame(maxWidth: .infinity)
                Text("What happened").frame(maxWidth: .infinity)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, Self.gutter)
            GeometryReader { geo in
                let width = max(0, (geo.size.width - Self.gutter) / 2)
                ZStack(alignment: .topLeading) {
                    ForEach(0...hours, id: \.self) { h in
                        HStack(spacing: 6) {
                            Text(Date(timeIntervalSince1970: Double(start + h * 3600)).formatted(.dateTime.hour()))
                                .font(.caption2).foregroundStyle(.secondary).frame(width: Self.gutter - 8, alignment: .trailing)
                            Rectangle().fill(Color(.separator)).frame(height: 0.5)
                        }
                        .frame(height: 12)
                        .offset(y: CGFloat(h) * Self.hourHeight - 6)
                    }
                    ForEach(Array(planned.enumerated()), id: \.offset) { _, b in
                        block(b, dashed: true, start: start).frame(width: max(0, width - 2)).offset(x: Self.gutter, y: y(b.start, start))
                    }
                    ForEach(Array(happened.enumerated()), id: \.offset) { _, b in
                        block(b, dashed: false, start: start).frame(width: max(0, width - 2))
                            .offset(x: Self.gutter + width, y: y(b.start, start))
                    }
                    if now > start && now < last {
                        Rectangle().fill(Color.red).frame(height: 1.5).offset(x: Self.gutter, y: y(now, start)).allowsHitTesting(false)
                    }
                }
            }
            .frame(height: CGFloat(hours) * Self.hourHeight)
        }
    }

    private func y(_ t: Int, _ start: Int) -> CGFloat { CGFloat(t - start) / 3600 * Self.hourHeight }

    private func block(_ b: GroupActivity.Block, dashed: Bool, start: Int) -> some View {
        let tree = model.state.categories
        let colour = tree.nodes.first { $0.name == b.category }.map { Theme.color(category: $0.id, tree: tree) } ?? .gray
        let height = max(y(b.end ?? b.start, start) - y(b.start, start) - 2, 0)
        return HStack(spacing: 0) {
            Rectangle().fill(colour).frame(width: 3)
            Text(b.title).font(.caption2.weight(.semibold)).lineLimit(height < 24 ? 1 : 2)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(height: height, alignment: .top)
        .background(dashed ? Theme.card : colour.opacity(0.2))
        .overlay {
            if dashed {
                RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(colour, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(b.title), \(b.category)")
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
                    Text("Group membership automatically shares your name, scores, rings, and today’s activity titles, categories and times. Leave the group to stop sharing.")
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
