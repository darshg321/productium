import SwiftUI
import ProductiumCore

// v2.1 §2.5: the evening deck, the drafts row on Today, and the reality check's card (§11.1).

/// "3 drafts to confirm": today's drafts, confirmed in a batch whenever you like (the deck), most of all in the evening.
struct DraftsCard: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        let cards = model.deckCards(now: now)
        if !cards.isEmpty {
            Button { model.showCloseDay = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "rectangle.stack").font(.title3).foregroundStyle(.indigo)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(cards.count) draft\(cards.count == 1 ? "" : "s") to confirm").font(.subheadline.weight(.semibold))
                        Text(cards[0].line(tree: model.state.categories, calendar: model.cal)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

/// The reality check that fired and wasn't answered from the notification.
struct CheckCard: View {
    @Environment(AppModel.self) private var model
    @State private var other = ""

    var body: some View {
        if let c = model.openCheck {
            Card {
                CardHeader(title: "What were you doing at \(TimeText.clock(c.at, model.cal))?", symbol: "camera.viewfinder", color: .purple,
                           detail: Date().timeIntervalSince(c.at) > RealityChecks.answerWithin ? "late" : nil)
                HStack(spacing: 8) {
                    ForEach(c.choices, id: \.self) { choice in
                        Button(choice) { withAnimation { model.answerCheck(choice) } }.buttonStyle(.bordered).lineLimit(1)
                    }
                }
                .font(.subheadline.weight(.medium))
                TextField("Something else", text: $other).onSubmit {
                    let t = other.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { withAnimation { model.answerCheck(t) } }
                }
            }
        }
    }
}

/// Close the Day as a card stack: each draft is a card. Right: it's right. Left: fix it. Not Sure: leave it unlabelled.
/// Then mood, anything else, and the day is confirmed. Goal: under a minute.
struct CloseDaySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var fixing: DeckCard?
    @State private var other = ""
    @State private var note = ""
    @State private var skipped: Set<String> = []
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The answer buttons go one per line at accessibility sizes (side by side they broke a letter per line).
    private var buttonRow: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
    }

    var body: some View {
        let cards = model.deckCards().filter { !skipped.contains($0.id) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let card = cards.first {
                        Text("\(cards.count) to go").font(.subheadline).foregroundStyle(.secondary)
                        PeekStack(remaining: cards.count, next: cards.dropFirst().first?.title,
                                  onLeft: { fixing = card }, onRight: { model.answer(card, .right) }) {
                            draft(card)
                        }
                        controls(card)
                        Button("Skip the Rest") { skipped.formUnion(cards.map(\.id)) }
                            .font(.footnote).frame(maxWidth: .infinity)
                    } else {
                        finish
                    }
                }
                .padding(16)
                .animation(.snappy, value: cards.map(\.id))
            }
            .background(Theme.background)
            .navigationTitle(model.canCloseDay(now: Date()) ? "Confirm Today" : "Today's Drafts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
            .sheet(item: $fixing) { card in fix(card) }
        }
    }

    private func draft(_ card: DeckCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(TimeText.clock(card.start, model.cal))–\(TimeText.clock(card.end, model.cal)) · \(minutesLabel(card.minutes))")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            // Nothing seen: ask, rather than a card called "Something" whose Correct button can't be used.
            Text(card.question ?? card.title ?? "What were you doing?").font(.title3.weight(.semibold))
            if card.question == nil, let c = card.category {
                Text(model.state.categories.pathText(c)).font(.subheadline).foregroundStyle(.secondary)
            }
            Label(card.source, systemImage: card.source.contains("laptop") ? "laptopcomputer" : card.source.contains("phone") ? "iphone" : "sparkles")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func controls(_ card: DeckCard) -> some View {
        if case .inference(let id) = card.kind, let q = model.state.inference.pending.first(where: { $0.id == id }) {
            buttonRow {
                ForEach(q.answers.filter { $0.plainKey != "somethingelse" }, id: \.self) { a in
                    Button(a) { withAnimation { model.answer(card, .reply(a)) } }.buttonStyle(.bordered)
                }
                Button("Not Sure") { withAnimation { model.answer(card, .notSure) } }.buttonStyle(.bordered).tint(.secondary)
            }
        } else {
            // The arrows are the swipe directions: left fixes it, up leaves it unlabelled, right confirms it.
            buttonRow {
                Button { fixing = card } label: { Label("Fix", systemImage: "arrow.left") }.buttonStyle(.bordered)
                Button { withAnimation { model.answer(card, .notSure) } } label: { Label("Not Sure", systemImage: "arrow.up") }
                    .buttonStyle(.bordered).tint(.secondary)
                Button { withAnimation { model.answer(card, .right) } } label: { Label("Correct", systemImage: "arrow.right") }
                    .buttonStyle(.borderedProminent).disabled(card.title == nil)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func fix(_ card: DeckCard) -> some View {
        NavigationStack {
            List {
                Section(card.line(tree: model.state.categories, calendar: model.cal)) {
                    ForEach(card.choices, id: \.title) { g in
                        Button(g.title) { model.answer(card, .fix(g)); fixing = nil }
                    }
                    TextField("Other", text: $other).onSubmit {
                        let t = other.trimmingCharacters(in: .whitespaces)
                        guard !t.isEmpty else { return }
                        model.answer(card, .other(t))
                        other = ""
                        fixing = nil
                    }
                }
            }
            .navigationTitle("What Was It?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { fixing = nil } } }
        }
        .presentationDetents([.medium])
    }

    private var finish: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Drafts done", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
            MoodButtons(now: Date())
            if let bed = model.sleepTarget {
                Label(SleepGame.line(bed, calendar: model.cal) + (model.sleepStreak > 0 ? " · sleep streak \(model.sleepStreak)" : ""),
                      systemImage: "moon.zzz.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.indigo)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Anything else today?").font(.subheadline.weight(.semibold))
                TextField("e.g. an hour of asic after dinner, math test Friday", text: $note, axis: .vertical).lineLimit(1...4)
                    .padding(10).background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if model.canCloseDay(now: Date()) && !model.closedToday {
                Button {
                    model.confirmDay(note: note)
                    dismiss()
                } label: { Text("Confirm Today").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                Text("What you skipped becomes its guess, marked as one. The streak counts the day.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Button("Done") {
                    let said = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !said.isEmpty { Task { _ = await model.submit(said, context: "Anything else today?") } }
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
        }
    }
}

/// v2.1 §4.3: once, on the days before they'd start: tasks still missing details. Never a notification.
struct DetailsMention: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        let missing = model.tasksNeedingDetails(now: now)
        if !missing.isEmpty {
            Button { model.deepLink = "productium://board" } label: {
                Label("\(missing.count) task\(missing.count == 1 ? " needs" : "s need") details for a better plan", systemImage: "list.bullet.clipboard")
                    .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}
