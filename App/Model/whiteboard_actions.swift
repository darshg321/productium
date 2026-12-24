import Foundation
import ProductiumCore

extension AppModel {
    func refreshWhiteboard() async {
        guard !whiteboardSyncing else { whiteboardAgain = true; return }
        guard let client = WhiteboardClient() else {
            whiteboardPending = []
            whiteboardBoard = nil
            whiteboardError = false
            return
        }
        if whiteboardBoard != client.board { whiteboardPending = [] }
        whiteboardBoard = client.board
        whiteboardSyncing = true
        defer {
            whiteboardSyncing = false
            if whiteboardAgain { whiteboardAgain = false; Task { await refreshWhiteboard() } }
        }
        do {
            let requests = try await client.requests()
            guard !Task.isCancelled, WhiteboardClient()?.board == client.board else { return }
            whiteboardPending = requests.filter { $0.kind != .note && state.taskApprovalReceipts[$0.source(on: client.board).key] == nil }
            whiteboardError = false
            for note in requests where note.kind == .note {
                guard !Task.isCancelled, WhiteboardClient()?.board == client.board else { return }
                try await take(note, client)
            }
            for request in requests where request.kind != .note {
                guard !Task.isCancelled, WhiteboardClient()?.board == client.board else { return }
                if let receipt = state.taskApprovalReceipts[request.source(on: client.board).key] {
                    do { try await client.answer(request, receipt: receipt) }
                    catch { whiteboardError = true }
                }
            }
        } catch {
            if !Task.isCancelled { whiteboardError = true }
        }
    }

    /// A note goes to the Inbox as if you'd typed it there. It's remembered before it's sent, and the outbox keeps it if
    /// Claude can't be reached, so an answer that never arrives can't add it twice.
    private func take(_ note: WhiteboardRequest, _ client: WhiteboardClient) async throws {
        let key = LocalStore.Key.boardNotes
        var taken: [String: String] {
            get { LocalStore.defaults.dictionary(forKey: key) as? [String: String] ?? [:] }
            set { LocalStore.defaults.set(newValue, forKey: key) }
        }
        if taken[note.id] == nil {
            let images = await client.pictures(note).map(\.image)
            // Its picture couldn't be fetched this time: next time.
            if note.text.isEmpty && images.isEmpty { return }
            taken[note.id] = BoardNotes.queued
            let done = await submit(note.text, images: images, context: BoardNotes.context(was: note.was))
            if done, let turn = state.conversation.turns.last {
                taken[note.id] = BoardNotes.line(changes: turn.applied.changes, needsYou: approvals.contains { $0.turnId == turn.id })
            } else if !done, !state.outbox.items.contains(where: { $0.text == note.text && $0.context?.hasPrefix(BoardNotes.mark) == true }) {
                taken[note.id] = nil
                throw URLError(.cannotWriteToFile)
            }
            log(.box, "board_note", ["sent": "\(done)", "images": "\(images.count)", "edited": "\(note.was != nil)"])
        }
        try await client.took(note, line: taken[note.id] ?? "")
        taken[note.id] = nil
    }
}
