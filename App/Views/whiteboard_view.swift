import SwiftUI
import WebKit
import os
import ProductiumCore

private let boardLog = Logger(subsystem: "app.productium", category: "board")

struct WhiteboardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// v2.1 §4.1: the Board tab (no Close; the web view stays alive across tab switches).
    var inTab = false
    @State private var session: WhiteboardClient.Session?
    @State private var error: String?
    @State private var showRequests = false
    @State private var showDevices = false
    @State private var renewed = false
    /// Times the web view was rebuilt after its page process ended (once, then the error shows).
    @State private var restarts = 0

    var body: some View {
        NavigationStack {
            Group {
                if let client = WhiteboardClient() {
                    if let session, session.scope == client.board {
                        WhiteboardCanvas(url: client.url, session: session) { event in handle(event) }
                            .id("\(session.id)-\(restarts)")
                    } else if let error {
                        ContentUnavailableView {
                            Label("Board Unavailable", systemImage: "rectangle.dashed")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("Reconnect") { Task { await connect(reset: true) } }
                        }
                    } else {
                        ProgressView("Opening Board…")
                    }
                } else {
                    ContentUnavailableView {
                        Label("Connect to Productium", systemImage: "rectangle.dashed")
                    } description: {
                        Text("Add your Productium server key to sync your Board.")
                    } actions: {
                        NavigationLink("Add Key") { ClaudeSettings() }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Board")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inTab { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if WhiteboardClient() != nil {
                        Button("Review selections", systemImage: "list.bullet.rectangle") { showRequests = true }
                        Button("Use on Another Device", systemImage: "laptopcomputer.and.iphone") { showDevices = true }
                    }
                }
            }
            .sheet(isPresented: $showRequests) { WhiteboardRequests() }
            .sheet(isPresented: $showDevices) { WhiteboardDevices() }
            .task { await connect() }
        }
    }

    private func handle(_ event: String) {
        switch event {
        case "review": showRequests = true
        case "note": Task { await model.refreshWhiteboard() }
        case "loading": model.boardStatus = "loading"
        case "ready":
            model.boardStatus = "ready"
            model.log(.lifecycle, "board_ready")
        case "signedOut":
            // An idle session lapses (server `WB_SESSION_IDLE_DAYS`): get a new one once before showing the error.
            self.session = nil
            if renewed { fail("This session was disconnected.") }
            else { renewed = true; Task { await connect(reset: true) } }
        case "failed":
            self.session = nil
            fail("The Board page couldn't load.")
        case "ended":
            // The page's web process was killed (out of memory) or crashed: a dead web view stays blank and ignores
            // touches, so build a new one once, then say so.
            boardLog.error("web content process ended (restarts: \(restarts, privacy: .public))")
            model.log(.error, "board_process_ended", ["restarts": "\(restarts)"])
            if restarts == 0 { restarts += 1; model.boardStatus = "loading" }
            else { self.session = nil; fail("The Board stopped working. Reconnect to try again.") }
        default:
            // "crash:<message>" took the page down (it shows its own Reload); "error:<message>" is logged only.
            let crashed = event.hasPrefix("crash:")
            let message = String(event.drop(while: { $0 != ":" }).dropFirst())
            boardLog.error("page \(crashed ? "crash" : "error", privacy: .public): \(message, privacy: .public)")
            model.log(.error, crashed ? "board_crash" : "board_error", level: crashed ? .error : .warn, ["message": message])
            if crashed { model.boardStatus = "error: \(message)" }
        }
    }

    private func fail(_ message: String) {
        error = message
        model.boardStatus = "error: \(message)"
    }

    private func connect(reset: Bool = false) async {
        error = nil
        guard let client = WhiteboardClient() else { model.boardStatus = "error: no server key"; return }
        model.boardStatus = "loading"
        do {
            let session = try await client.session(reset: reset)
            guard WhiteboardClient()?.board == client.board, !Task.isCancelled else { return }
            self.session = session
        } catch {
            if !Task.isCancelled { fail("Couldn't connect. Check your connection and try again.") }
        }
    }
}

private struct WhiteboardCanvas: UIViewRepresentable {
    let url: URL
    let session: WhiteboardClient.Session
    let onEvent: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(url: url, onEvent: onEvent) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "whiteboard")
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(session), let payload = String(data: data, encoding: .utf8),
           let encodedURL = try? encoder.encode(url.absoluteString), let page = String(data: encodedURL, encoding: .utf8) {
            config.userContentController.addUserScript(WKUserScript(
                source: "if (location.href === \(page)) window.__PRODUCTIUM__ = \(payload);",
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        // The app's own background until the page paints (no white flash in dark mode).
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        web.scrollView.backgroundColor = .systemBackground
        if AppInfo.isDev { web.isInspectable = true }
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.onEvent = onEvent }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "whiteboard")
        view.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let url: URL
        var onEvent: (String) -> Void

        init(url: URL, onEvent: @escaping (String) -> Void) {
            self.url = url
            self.onEvent = onEvent
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            navigationAction.targetFrame?.isMainFrame == true && navigationAction.request.url == url ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard navigationResponse.isForMainFrame, navigationResponse.response.url == url,
                  (navigationResponse.response as? HTTPURLResponse)?.statusCode == 200 else {
                onEvent("failed")
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onEvent("failed") }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onEvent("ended") }

        /// A new page load (the first, a Reload from the page's error screen): not ready until the page says so.
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { onEvent("loading") }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.frameInfo.request.url == url, let action = message.body as? String,
                  ["review", "note", "signedOut", "ready"].contains(action) || action.hasPrefix("crash:") || action.hasPrefix("error:")
            else { return }
            onEvent(String(action.prefix(400)))
        }
    }
}

struct WhiteboardRequests: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selection: WhiteboardRequest?
    @State private var decline: WhiteboardRequest?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let board = model.whiteboardBoard, board == WhiteboardClient()?.board {
                    ForEach(model.whiteboardPending.filter { model.state.taskApprovalReceipts[$0.source(on: board).key] == nil }) { request in
                        Button { selection = request } label: {
                            VStack(alignment: .leading) {
                                Text(request.kind == .attach ? "Attach to Task" : request.kind == .refine ? "Refine Selection" : "Create Task")
                                Text(request.text.isEmpty ? "\(request.fileIds.count) selected images" : request.text)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .swipeActions { Button("Decline", role: .destructive) { decline = request } }
                    }
                }
                if model.whiteboardSyncing { ProgressView() }
                else if model.whiteboardError { Text("Couldn't sync with the Board. Pull down to retry.").foregroundStyle(.secondary) }
                else if model.whiteboardPending.isEmpty { Text("No selections to review.").foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(Theme.alert) }
            }
            .refreshable { await model.refreshWhiteboard() }
            .task { await model.refreshWhiteboard() }
            .navigationTitle("Board Requests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
            .sheet(item: $selection) { request in
                if let board = model.whiteboardBoard, board == WhiteboardClient()?.board {
                    WhiteboardReview(request: request, board: board)
                }
            }
            .alert("Decline this selection?", isPresented: Binding(get: { decline != nil }, set: { if !$0 { decline = nil } }), presenting: decline) { request in
                Button("Decline", role: .destructive) {
                    guard let board = model.whiteboardBoard, board == WhiteboardClient()?.board else { return }
                    do {
                        try model.dismissTaskRequest(request.source(on: board))
                        Task { await model.refreshWhiteboard() }
                    } catch { self.error = "Couldn't save the decision." }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("The original selection stays on the board.") }
        }
    }
}

private struct WhiteboardReview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: WhiteboardRequest
    let board: String
    @State private var target: UUID?
    @State private var showEditor = false

    var body: some View {
        let tasks = model.state.items.filter { $0.isOpen && ($0.parentId == nil || request.kind == .attach) }
        NavigationStack {
            Form {
                let source = request.source(on: board)
                if !source.text.isEmpty { Text(source.text).lineLimit(5) }
                Picker("Task", selection: $target) {
                    Text(request.kind == .attach ? "Choose a task" : "New task").tag(nil as UUID?)
                    ForEach(tasks) { task in Text(task.title).tag(Optional(task.id)) }
                }
                Button("Review") { showEditor = true }
                    .disabled(request.kind == .attach && target == nil)
            }
            .navigationTitle("Board Selection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                let proposed = request.taskId.flatMap(UUID.init(uuidString:))
                let named = tasks.filter { $0.title.compare(request.taskName ?? "", options: .caseInsensitive) == .orderedSame }
                let linked = tasks.filter { task in
                    (task.sourceLinks ?? []).contains { $0.board == board && !Set($0.elementIds).isDisjoint(with: request.elementIds) }
                }
                if let proposed, tasks.contains(where: { $0.id == proposed }) { target = proposed }
                else if named.count == 1 { target = named.first?.id }
                else if linked.count == 1 { target = linked.first?.id }
            }
            .sheet(isPresented: $showEditor, onDismiss: {
                if model.state.taskApprovalReceipts[request.source(on: board).key] != nil { dismiss() }
            }) {
                TaskEditor(item: tasks.first { $0.id == target }, request: request, board: board)
            }
        }
    }
}

private struct WhiteboardDevices: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code: WhiteboardClient.Code?
    @State private var devices: [WhiteboardClient.Device] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if WhiteboardClient() != nil { Text(ClaudeClient.defaultURL.absoluteString).textSelection(.enabled) }
                    if let code {
                        Text(code.code).font(.title.monospaced()).textSelection(.enabled)
                        Text("One use · expires after \(code.expiresIn / 60) minutes").foregroundStyle(.secondary)
                    }
                    Button("Get Pairing Code") { Task { await pair() } }
                } header: { Text("Pair a Browser or Laptop") } footer: {
                    Text("Open the address on the other device and type the code. On a Linux laptop, the Board then has Track This Laptop: one line to paste, and its time fills in your day by itself.")
                }
                Section("Connected Devices") {
                    ForEach(devices) { device in
                        LabeledContent(device.label, value: device.seen.map { Date(timeIntervalSince1970: $0) }.map { "\($0.relativeDay) \($0.hm)" } ?? "")
                            .swipeActions { Button("Revoke", role: .destructive) { Task { await revoke(device.id) } } }
                    }
                }
                if let error { Text(error).foregroundStyle(Theme.alert) }
            }
            .navigationTitle("Use on Another Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } } }
            .task { await refresh() }
            .refreshable { await refresh() }
        }
    }

    private func refresh() async {
        guard let client = WhiteboardClient() else { return }
        do { devices = try await client.devices(); error = nil }
        catch { if !Task.isCancelled { self.error = "Couldn't load connected devices." } }
    }

    private func pair() async {
        guard let client = WhiteboardClient() else { return }
        do { code = try await client.pair(); error = nil }
        catch { self.error = "Couldn't get a pairing code." }
    }

    private func revoke(_ id: String) async {
        guard let client = WhiteboardClient() else { return }
        do { try await client.revoke(id); await refresh() }
        catch { self.error = "Couldn't revoke access." }
    }
}
