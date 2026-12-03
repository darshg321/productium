import Foundation
import ProductiumCore

extension V12 {
    static var boxMessageCases: [V12Case] {
        let now = World.at(19, 9)
        func entry(_ title: String, _ category: CategoryID, _ start: Date, _ end: Date) -> Entry {
            Entry(title: title, start: start, end: end, category: category, source: .you, createdAt: end)
        }
        let club = entry("CS club", CategoryTree.extracurricular, World.at(18, 15), World.at(18, 16))
        let media = entry("Media", CategoryTree.work, World.at(18, 16), World.at(18, 17))
        let sleep = entry("Sleep", CategoryTree.sleep, World.at(19, 2, 4), World.at(19, 8, 40))
        func start(_ text: String, as known: Entry) -> V12Case {
            V12Case(id: "v177-\(text.replacingOccurrences(of: " ", with: "-"))", why: "Reuse saved names and filing", now: now,
                    setup: { $0.entries = [known] }, turns: [text],
                    reference: [[BoxOp(.entry, .start, BoxFields(title: known.title, category: known.category))]],
                    check: { state in
                        let running = TimeLog.running(state.entries)
                        return running?.title == known.title && running?.category == known.category && running?.start == now
                            ? [] : ["Expected to start \(known.title) in \(known.category)"]
                    })
        }
        return [
            start("cs club", as: club),
            start("start cs club activity", as: club),
            start("meida", as: media),
            V12Case(id: "v177-past-minutes", why: "Backfill a duration with the known title", now: now,
                    setup: { $0.entries = [media] }, turns: ["past 20 minutes were meida"],
                    reference: [[BoxOp(.entry, .add, BoxFields(title: media.title, start: "08:40", end: "now", category: media.category))]],
                    check: { state in
                        state.entries.contains { $0.title == media.title && $0.category == media.category && $0.start == World.at(19, 8, 40) && $0.end == now }
                            ? [] : ["Expected a 20-minute Media log"]
                    }),
            V12Case(id: "v177-done-getting-ready", why: "Use the gap, not logged Sleep", now: now,
                    setup: { $0.entries = [sleep] }, turns: ["done getting ready"],
                    reference: [[BoxOp(.entry, .add, BoxFields(title: "Getting ready", start: "08:40", end: "now", category: CategoryTree.gettingReady))]],
                    check: { state in
                        var errors: [String] = []
                        if state.entries.first(where: { $0.id == sleep.id }) != sleep { errors.append("Sleep was changed") }
                        if !state.entries.contains(where: { $0.category == CategoryTree.gettingReady && $0.start == sleep.end && $0.end == now }) {
                            errors.append("Getting ready should fill the gap from 8:40 to 9:00")
                        }
                        return errors
                    }),
            V12Case(id: "v177-correction", why: "Reverse and replace a turn instead of noting a preference", now: now,
                    setup: { $0.entries = [sleep] },
                    turns: ["Change the end of this morning’s Sleep log from 8:40 AM to 7:30 AM, and start Commute now.", "no don't trim sleep, just start commute"],
                    reference: [[BoxOp(.entry, .change, ref: EntryRef.entry(sleep.id), BoxFields(end: "07:30")),
                                 BoxOp(.entry, .start, BoxFields(title: "Commute", category: CategoryTree.travel))],
                                [BoxOp(.entry, .start, BoxFields(title: "Commute", category: CategoryTree.travel))]],
                    check: { state in
                        state.entries.first(where: { $0.id == sleep.id }) == sleep && TimeLog.running(state.entries)?.category == CategoryTree.travel
                            ? [] : ["Expected unchanged Sleep and a running Commute"]
                    }, revisionTurns: [1]),
        ]
    }
}
