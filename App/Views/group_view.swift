import SwiftUI
import ProductiumCore

struct GroupView: View {
    @Environment(AppModel.self) private var model
    @State private var groupId: String?
    @State private var board: (groupId: String, value: GroupActivityBoard)?
    @State private var activityUnavailable = false
    @State private var adding = false
    @State private var confirmLeave = false

    var body: some View {
        let groups = model.state.leaderboard.groups
        let group = groups.first { $0.id == groupId } ?? groups.first
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let g = group {
                        groupHeader(g, groups: groups)
                        if let board, board.groupId == g.id {
                            let members = board.value.members
                            if members.isEmpty {
                                Text("No members yet.").foregroundStyle(.secondary)
                            }
                            ForEach(members.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { member in
                                GroupMemberCard(member: member, isYou: member.id == g.memberId)
                            }
                        } else if activityUnavailable {
                            Text("Live group activity is unavailable. Pull to refresh or try again later.").foregroundStyle(.secondary)
                        } else {
                            ProgressView().frame(maxWidth: .infinity)
                        }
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
            .background(Theme.background)
            .navigationTitle("Group")
            .refreshable {
                if let group {
                    await model.refreshLeaderboards(force: true)
                    await refresh(group)
                }
            }
            .task(id: group?.id) {
                board = nil
                activityUnavailable = false
                guard let group else { return }
                model.queueGroupActivity()
                await model.refreshLeaderboards()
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

    private func refresh(_ group: BoardGroup) async {
        let fetched = try? await LeaderboardClient.activity(group)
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

    var body: some View {
        TitledCard(isYou ? "\(member.name) (you)" : member.name) {
            if let activity = member.activity, time(activity.dayEnd) > Date() {
                HStack(spacing: 16) {
                    ActivityRings(rings: activity.rings, lineWidth: 7).frame(width: 72, height: 72)
                    RingLegendRows(rings: activity.rings)
                    Spacer(minLength: 0)
                }
                if let current = activity.current {
                    activityRow(current, label: "Tracking", subtitle: "Since \(time(current.start).formatted(date: .omitted, time: .shortened))")
                }
                if let last = activity.last {
                    activityRow(last, label: "Last", subtitle: span(last))
                }
                if let updated = activity.updatedAt {
                    Text("Updated \(time(updated).formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !activity.schedule.isEmpty {
                    DisclosureGroup("Today’s Schedule") {
                        ForEach(Array(activity.schedule.enumerated()), id: \.offset) { _, block in
                            activityRow(block, label: nil, subtitle: span(block)).padding(.vertical, 3)
                        }
                    }
                }
            } else {
                Text("No activity shared today yet.").foregroundStyle(.secondary)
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
