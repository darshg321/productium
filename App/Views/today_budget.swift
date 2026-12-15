import SwiftUI
import ProductiumCore

// v2.0 §5.11: Today's middle. One ring (today's budget) with the queue under it: the top item large with Start, the
// rest in order, then "When you're ahead". No clock times for work; the forecast is labelled as one.

struct BudgetCard: View {
    @Environment(AppModel.self) private var model
    let now: Date
    @State private var showAll = false
    @State private var showing: WorkItem?

    var body: some View {
        let standing = model.standing(now: now)
        let queue = model.todayBudget(now: now)?.queue ?? []
        let picks = Set(model.openPicks(now: now).map(\.taskId))
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Queue")
            Card {
                AdaptiveStack(spacing: 16) {
                    ZStack {
                        RingArc(progress: standing.share == 0 ? 0 : min(1, Double(standing.done) / Double(standing.share)),
                                color: RingStyle.work, lineWidth: 12)
                        VStack(spacing: 0) {
                            Text(minutesLabel(standing.left)).font(.headline.monospacedDigit())
                            Text("left").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 84, height: 84)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Queue: \(minutesLabel(standing.done, .long)) of \(minutesLabel(standing.share, .long)) done")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(standing.share == 0 ? "Nothing required today" : "\(minutesLabel(standing.done, .long)) of \(minutesLabel(standing.share, .long))")
                            .font(.subheadline.weight(.semibold))
                        Text(standing.line).font(.subheadline).foregroundStyle(standing.onPace ? Color.secondary : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        if let forecast = standing.forecast(model.cal) {
                            Text(forecast).font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(model.todaysBonuses(now: now), id: \.kind) { b in
                            Text(b.line).font(.caption.weight(.medium)).foregroundStyle(Theme.focus)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if let waiting = standing.waiting {
                    Label(waiting, systemImage: "hourglass").font(.footnote).foregroundStyle(.orange)
                }
                if let first = queue.first {
                    Divider()
                    row(first, primary: true, picked: picks.contains(first.itemId))
                    ForEach(showAll ? Array(queue.dropFirst()) : Array(queue.dropFirst().prefix(2))) { q in
                        Divider()
                        row(q, primary: false, picked: picks.contains(q.itemId))
                    }
                    if queue.count > 3 {
                        Button(showAll ? "Show Less" : "\(queue.count - 3) More") { withAnimation { showAll.toggle() } }
                            .font(.subheadline).buttonStyle(.borderless)
                    }
                } else if let offer = standing.offer {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(offer.line).font(.headline)
                        if let buys = offer.buys { Text(buys).font(.subheadline).foregroundStyle(.secondary) }
                        Text("Optional. Worth a small bonus.").font(.caption).foregroundStyle(.secondary)
                        Button("Start") { model.startQueued(offer.itemId) }.buttonStyle(.borderedProminent)
                    }
                }
                if let anchors = model.dayAnchors(now: now) {
                    Label(anchors, systemImage: "clock")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        .accessibilityLabel("Later today: \(anchors)")
                }
            }
            let open = model.openWork
            if !open.isEmpty {
                SectionHeader("When You're Ahead")
                Card {
                    ForEach(Array(open.prefix(4).enumerated()), id: \.element.id) { i, q in
                        if i > 0 { Divider() }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(q.title).font(.body).lineLimit(2)
                                Text("No deadline · when you're ahead").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button { model.startQueued(q.itemId) } label: { Image(systemName: "play.fill") }
                                .buttonStyle(.bordered).buttonBorderShape(.circle)
                                .accessibilityLabel("Start \(q.title)")
                        }
                    }
                }
            }
        }
        .sheet(item: $showing) { i in NavigationStack { TaskDetailView(itemId: i.id) } }
    }

    @ViewBuilder private func row(_ q: QueueItem, primary: Bool, picked: Bool) -> some View {
        let item = model.state.items.first { $0.id == q.itemId }
        let color = item.map { Theme.color(for: $0, in: model.state) } ?? Theme.focus
        let running = model.running?.taskId == q.itemId
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                IconTile(symbol: item?.kind.symbol ?? "pencil.line", color: color, size: primary ? 38 : 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(q.title).font(primary ? .headline : .body).lineLimit(2)
                    Text(minutesLabel(q.minutes, .long) + (q.isReview ? " · review" : "") + (picked ? " · a group pick" : ""))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if primary, let item, let how = NextActions.how(item, hint: q.hint, items: model.state.items) {
                        Text(how).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { showing = item }
                Spacer(minLength: 4)
                if !primary && !running {
                    Button { model.startQueued(q.itemId) } label: { Image(systemName: "play.fill") }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.circle).tint(color)
                        .accessibilityLabel("Start \(q.title)")
                }
            }
            if primary {
                HStack(spacing: 8) {
                    if running {
                        Label("Running", systemImage: "record.circle").foregroundStyle(color)
                    } else {
                        Button("Start") { model.startQueued(q.itemId) }.buttonStyle(.borderedProminent).tint(color)
                    }
                    Button("Done") { withAnimation { model.complete(q.itemId) } }.buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }
                .font(.subheadline.weight(.medium))
            }
        }
    }
}

/// After you stop task work, once: how it felt against what you expected. Harder sizes up what's left.
struct SessionFeelCard: View {
    @Environment(AppModel.self) private var model
    let entry: Entry

    var body: some View {
        Card {
            Text("How did \(entry.title) go?").font(.subheadline.weight(.semibold)).lineLimit(2)
            HStack(spacing: 8) {
                ForEach(SessionFeel.allCases, id: \.self) { feel in
                    Button(feel.title) { withAnimation { model.recordFeel(feel, for: entry.id) } }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                }
            }
            .font(.subheadline.weight(.medium))
        }
    }
}

/// An entry that ran far past any plausible length was ended; this asks once when it really ended.
struct RunawayCard: View {
    @Environment(AppModel.self) private var model
    let stop: RunawayStop
    @State private var custom = Date()
    @State private var picking = false

    var body: some View {
        Card {
            CardHeader(title: "When Did It End?", symbol: "clock.badge.questionmark", color: .orange)
            Text(stop.question).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            ForEach(stop.options, id: \.at) { option in
                Button { withAnimation { model.answerRunaway(end: option.at) } } label: {
                    HStack {
                        Text(option.at.hm).font(.subheadline.weight(.semibold))
                        Text(option.why).font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
            if picking {
                DatePicker("Ended", selection: $custom, in: stop.start...stop.noticedAt)
                Button("Save") { withAnimation { model.answerRunaway(end: custom) } }.buttonStyle(.borderedProminent)
            }
            HStack(spacing: 16) {
                Button(picking ? "Cancel" : "Another Time") { picking.toggle() }
                Button("Keep \(stop.stoppedAt.hm)") { withAnimation { model.answerRunaway(end: nil) } }
            }
            .font(.subheadline).buttonStyle(.borderless)
        }
        .onAppear { custom = stop.stoppedAt }
    }
}

struct GapWindow: Identifiable {
    let interval: DateInterval
    var id: Date { interval.start }
}

/// One gap as several things: type them ("shower 20, dinner 30, then asic") or cut it and label each piece. A piece
/// can stay unanswered (it remains a gap) or be "Not sure" (Unlabelled).
struct GapPiecesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let gap: DateInterval
    @State private var pieces: [GapPiece] = []
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("shower 20, dinner 30, then homework", text: $text, axis: .vertical)
                    Button("Use This") { pieces = model.typedPieces(text, in: gap) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("Minutes after a name set its length; the last one takes what's left.")
                }
                ForEach(Array(pieces.enumerated()), id: \.element.id) { i, p in
                    Section("\(p.start.hm) – \(p.end.hm) · \(minutesLabel(p.minutes, .long))") {
                        TextField("What was it?", text: Binding(get: { pieces[i].title ?? "" }, set: { new in
                            pieces[i].title = new.isEmpty ? nil : new
                            pieces[i].unlabelled = false
                        }))
                        if p.title == nil, !p.unlabelled, let guess = p.guess {
                            Button("\(guess.title)?") { pieces[i] = GapPieces.accept(pieces[i]) }
                        }
                        Toggle("Not Sure", isOn: Binding(get: { pieces[i].unlabelled }, set: { on in
                            pieces[i].unlabelled = on
                            if on { pieces[i].title = nil }
                        }))
                        if p.minutes >= 10 {
                            Button("Cut in Half") {
                                pieces = model.guessed(GapPieces.divide(pieces, at: p.start.addingTimeInterval(p.end.timeIntervalSince(p.start) / 2)))
                            }
                        }
                        if i > 0 {
                            DatePicker("Starts", selection: Binding(get: { pieces[i].start }, set: { new in
                                pieces = GapPieces.move(pieces, divider: i - 1, to: new)
                            }), in: gap.start...gap.end, displayedComponents: .hourAndMinute)
                        }
                    }
                }
            }
            .navigationTitle("\(gap.start.hm) – \(gap.end.hm)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { model.labelGap(pieces); dismiss() }
                        .disabled(!pieces.contains { $0.title != nil || $0.unlabelled })
                }
            }
            .onAppear { if pieces.isEmpty { pieces = model.pieces(for: gap) } }
        }
        .presentationDetents([.large])
    }
}

/// In the evening: confirm today in the deck (v2.1 §2.5), which lights the streak.
struct CloseDayCard: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        if model.canCloseDay(now: now) {
            Card {
                let drafts = model.deckCards(now: now).count
                CardHeader(title: "Confirm Today", symbol: "checkmark.circle", color: .indigo,
                           detail: model.streak > 0 ? "\(model.streak) in a row" : nil)
                Text(drafts == 0 ? "Nothing to confirm. Confirm it when you're done."
                     : "\(drafts) draft\(drafts == 1 ? "" : "s") to swipe through, about a minute. What you skip becomes its guess.")
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                if let brief = model.tomorrowBrief(now: now) {
                    Text("Tomorrow: \(brief.workLine)").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Confirm Today") { model.showCloseDay = true }.buttonStyle(.borderedProminent)
            }
        } else if model.closedToday {
            Card(padding: 14) {
                Label("Day closed · \(model.streak) in a row" + (model.state.ledger.freezes > 0 ? " · \(model.state.ledger.freezes) freeze\(model.state.ledger.freezes == 1 ? "" : "s")" : ""),
                      systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
        }
    }
}
