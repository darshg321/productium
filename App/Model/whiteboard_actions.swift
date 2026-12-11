import Foundation
import ProductiumCore

extension AppModel {
    func refreshWhiteboard() async {
        guard !whiteboardSyncing else { return }
        guard let client = WhiteboardClient() else {
            whiteboardPending = []
            whiteboardBoard = nil
            whiteboardError = false
            return
        }
        if whiteboardBoard != client.board { whiteboardPending = [] }
        whiteboardBoard = client.board
        whiteboardSyncing = true
        defer { whiteboardSyncing = false }
        do {
            let requests = try await client.requests()
            guard !Task.isCancelled, WhiteboardClient()?.board == client.board else { return }
            whiteboardPending = requests.filter { state.taskApprovalReceipts[$0.source(on: client.board).key] == nil }
            whiteboardError = false
            for request in requests {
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
}
