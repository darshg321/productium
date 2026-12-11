import SwiftUI
import ProductiumCore

/// Saves a key and checks it (no tokens): the button with a spinner while it runs, then what came back.
struct SaveAndTest: View {
    @Environment(AppModel.self) private var model
    var title = "Save & Test"
    /// Who answers: "the server", "Hack Club AI".
    let service: String
    let save: () -> Void
    let verify: () async -> ClaudeClient.Check
    var then: () async -> Void = {}
    @State private var check: ClaudeClient.Check?
    @State private var testing = false

    var body: some View {
        Button {
            save()
            testing = true
            Task {
                let result = await verify()
                check = result
                model.serverOnline = result != .unreachable
                testing = false
                await then()
            }
        } label: {
            HStack {
                Text(title)
                Spacer()
                if testing { ProgressView() }
            }
        }
        .disabled(testing)
        if let check {
            switch check {
            case .ok: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .badKey:
                Label("\(service.prefix(1).uppercased() + service.dropFirst()) didn't accept that key", systemImage: "key.slash")
                    .foregroundStyle(Theme.alert)
            case .unreachable: Label("Couldn't reach \(service)", systemImage: "wifi.exclamationmark").foregroundStyle(Theme.alert)
            }
        }
    }
}
