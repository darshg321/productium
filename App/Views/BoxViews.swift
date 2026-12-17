import SwiftUI
import PhotosUI
import PDFKit
import UniformTypeIdentifiers
import ProductiumCore

struct DumpBox: View {
    @Environment(AppModel.self) private var model
    @State private var picks: [PhotosPickerItem] = []
    @State private var importing = false
    @FocusState private var focused: Bool
    /// Typing stays in the view: writing each keystroke to `model.state` re-rendered every screen reading the state.
    /// The draft is saved once typing pauses, on send, and when the box goes away.
    @State private var text = ""
    @State private var loaded = false
    @State private var saveDraft: Task<Void, Never>?

    var body: some View {
        Card {
            CardHeader(title: "Inbox", symbol: "tray.and.arrow.down.fill", color: .blue, detail: phase)
            // An old reply that never went out is yours to send or drop.
            ForEach(model.state.outbox.pending(now: Date()), id: \.id) { item in
                VStack(alignment: .leading, spacing: 4) {
                    let label = item.text.isEmpty ? "Screenshot" : item.text
                    Text("Not sent \(item.at.relativeDay) at \(item.at.hm): “\(label)”").font(.subheadline).lineLimit(3)
                    if let e = item.lastError { Text(e).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    HStack(spacing: 16) {
                        Button("Retry") { model.resendOutbox(item.id) }
                        Button("Delete", role: .destructive) { model.discardOutbox(item.id) }
                    }
                    .font(.subheadline).buttonStyle(.borderless).disabled(model.busy.contains(.dump))
                }
            }
            TextField("What's due, what happened, what changed?", text: $text, axis: .vertical)
                .font(.body)
                .lineLimit(2...8)
                .focused($focused)
            let images = model.draftImages
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(images) { pic in
                            Image(uiImage: pic.image).resizable().scaledToFill()
                                .frame(width: 54, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    Button { model.removeDraftImage(pic.file) } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, .black.opacity(0.6))
                                    }
                                    .padding(3)
                                    .accessibilityLabel("Remove image")
                                }
                        }
                    }
                }
            }
            HStack {
                PhotosPicker(selection: $picks, maxSelectionCount: 6, matching: .images) {
                    Image(systemName: "photo.on.rectangle").font(.title3)
                }
                .accessibilityLabel("Add screenshots")
                Button { importing = true } label: { Image(systemName: "doc.badge.plus").font(.title3) }
                    .accessibilityLabel("Add a PDF or file")
                VoiceButton()
                Spacer()
                if model.busy.contains(.dump) {
                    ProgressView()
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill").font(.title)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                }
            }
            .buttonStyle(.borderless)
            if let echo = model.boxEcho {
                VStack(alignment: .trailing, spacing: 6) {
                    Text(echo)
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text(model.boxStream ?? "Thinking…")
                        .font(.subheadline)
                        .foregroundStyle(model.boxStream == nil ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(model.taskLinks) { link in
                HStack(spacing: 16) {
                    Text(link.question).font(.subheadline).lineLimit(2)
                    Spacer()
                    Button("Yes") { withAnimation { model.answerTaskLink(link, yes: true) } }
                    Button("No") { withAnimation { model.answerTaskLink(link, yes: false) } }.foregroundStyle(.secondary)
                }
                .font(.subheadline).buttonStyle(.borderless)
            }
            if !model.state.conversation.isEmpty { ThreadView() }
        }
        .animation(.easeOut(duration: 0.2), value: model.state.conversation.turns.count)
        .onChange(of: picks) { _, items in Task { await load(items) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image, .plainText], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { importFiles(urls) }
        }
        .onAppear {
            if !loaded { text = model.draftText; loaded = true }
        }
        .onChange(of: model.draftText) { _, new in if new != text && saveDraft == nil { text = new } }
        .onChange(of: text) { _, new in
            saveDraft?.cancel()
            saveDraft = Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled else { return }
                storeDraft(new)
            }
        }
        .onChange(of: focused) { _, on in
            model.boxFocused = on
            if !on { storeDraft(text) }
        }
        .onDisappear { storeDraft(text) }
    }

    private func storeDraft(_ t: String) {
        saveDraft?.cancel()
        saveDraft = nil
        if model.draftText != t { model.draftText = t }
    }

    private var phase: String? {
        switch model.boxPhase {
        case .saved: return "Saved"
        case .working: return "Working…"
        case .needsChoice: return "Needs a choice"
        case .failed: return "Not sent"
        case .done, nil: return nil
        }
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.state.draft.imageFiles.isEmpty }

    private func send() {
        let t = text, imgs = model.draftImages.map(\.ai)
        storeDraft(t)
        focused = false
        // v2.0 §5.5: the message leaves the field at once (it is echoed while the reply streams); it comes back if it
        // could neither be sent nor saved.
        text = ""
        Task {
            let sent = await model.submit(t, images: imgs, source: .app)
            let queued = model.state.outbox.items.contains {
                $0.text == t.trimmingCharacters(in: .whitespacesAndNewlines) && ($0.images ?? []) == imgs
            }
            if !sent && !queued && text.isEmpty { text = t }
            if (sent || queued) && (text == t || text.isEmpty) {
                model.clearDraft()
                text = ""
                picks = []
            }
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        var out: [Data] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data),
                  let jpg = Self.jpeg(img, side: 1280) else { continue }
            out.append(jpg)
        }
        model.addDraftImages(out)
        picks = []
    }

    /// The most PDF pages one message takes.
    static let pdfPages = 10

    /// §13 Q4: a school calendar, syllabus or handout as a file. PDF pages go as images (tables keep their layout),
    /// text files into the box.
    private func importFiles(_ urls: [URL]) {
        var out: [Data] = [], texts: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let type = UTType(filenameExtension: url.pathExtension)
            if type?.conforms(to: .pdf) == true, let doc = PDFDocument(url: url) {
                for i in 0..<max(0, min(doc.pageCount, Self.pdfPages - out.count)) {
                    guard let page = doc.page(at: i) else { continue }
                    let box = page.bounds(for: .mediaBox)
                    let scale = 1568 / max(box.width, box.height, 1)
                    let img = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
                    if let jpg = img.jpegData(compressionQuality: 0.75) { out.append(jpg) }
                }
            } else if type?.conforms(to: .image) == true, let data = try? Data(contentsOf: url), let img = UIImage(data: data),
                      let jpg = Self.jpeg(img, side: 1568) {
                out.append(jpg)
            } else if let t = try? String(contentsOf: url, encoding: .utf8), !t.isEmpty {
                texts.append(String(t.prefix(8000)))
            }
        }
        if !out.isEmpty { model.addDraftImages(out) }
        if !texts.isEmpty { text = ([text] + texts).filter { !$0.isEmpty }.joined(separator: "\n\n") }
    }

    static func jpeg(_ img: UIImage, side: CGFloat) -> Data? {
        let scale = min(1, side / max(img.size.width, img.size.height, 1))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.75)
    }
}

struct ThreadView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Only the latest receipt; past prompts and their details are in Settings → Past Prompts.
        let turns = model.state.conversation.turns
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            ForEach(Array(turns.suffix(1))) { t in
                TurnView(turn: t)
            }
            HStack {
                Spacer()
                Button(model.state.conversation.clearTitle) { withAnimation { model.clearConversation() } }
                    .font(.subheadline).foregroundStyle(.secondary).buttonStyle(.borderless)
            }
        }
        .transition(.opacity)
    }
}

struct TurnView: View {
    @Environment(AppModel.self) private var model
    let turn: ConversationTurn
    @State private var showCall: AICall?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .trailing, spacing: 6) {
                if !turn.images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(turn.images.indices, id: \.self) { i in
                            if let data = Data(base64Encoded: turn.images[i].base64), let img = UIImage(data: data) {
                                Image(uiImage: img).resizable().scaledToFill()
                                    .frame(width: 40, height: 54)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                        }
                    }
                }
                if !turn.text.isEmpty {
                    Text(turn.text)
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)

            Text(turn.reply)
                .font(.subheadline)
                .foregroundStyle(turn.failed ? Theme.alert : .primary)
                .fixedSize(horizontal: false, vertical: true)
            if let d = turn.detail {
                DisclosureGroup("Details") {
                    Text(d).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
            }
            ForEach(Array((turn.queries ?? []).enumerated()), id: \.offset) { _, q in
                LiveChart(query: q, title: turn.text.isEmpty ? nil : String(turn.text.prefix(60)))
            }
            ForEach(turn.applied.changes, id: \.self) { c in
                Label(c, systemImage: c.hasPrefix("(undone)") ? "arrow.uturn.backward" : "checkmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(turn.applied.problems, id: \.self) { p in
                Label(p, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            ForEach(model.approvals.filter { $0.turnId == turn.id }) { a in
                ApprovalRow(approval: a)
            }
            HStack(spacing: 16) {
                if model.undoTurnId == turn.id { Button("Undo") { withAnimation { model.undo() } } }
                Spacer()
                if let c = model.call(turn.callId) {
                    Button("Details") { showCall = c }.foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .sheet(item: $showCall) { c in
            NavigationStack {
                AICallDetailView(call: c)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showCall = nil } } }
            }
        }
    }
}

/// One Approve / Decline (0.3, J2): a risky box change or an alarm the insight pass proposed.
struct ApprovalRow: View {
    @Environment(AppModel.self) private var model
    let approval: Approval

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(approval.why, systemImage: approval.addsAlarm ? "alarm" : "hand.raised")
                .font(.footnote).foregroundStyle(.orange)
            if approval.addsAlarm && !model.state.integrations.alarms {
                Text("Full-Screen Alarms are off. Allow turns them on.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(approval.addsAlarm ? "Allow" : "Approve") { withAnimation { model.approve(approval.id) } }
                    .buttonStyle(.borderedProminent)
                Button(approval.addsAlarm ? "No" : "Decline") { withAnimation { model.decline(approval.id) } }
                    .buttonStyle(.bordered)
            }
            .font(.subheadline)
        }
    }
}

/// v2.1 §11.2: hold to talk; what you said is one Box turn, like typing it.
struct VoiceButton: View {
    @Environment(AppModel.self) private var model
    @State private var voice = VoiceInput.shared
    @State private var held = false

    var body: some View {
        Image(systemName: voice.listening ? "waveform.circle.fill" : "mic.circle")
            .font(.title2)
            .foregroundStyle(voice.listening ? Color.red : Color.accentColor)
            .symbolEffect(.variableColor.iterative, isActive: voice.listening)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !held else { return }
                    held = true
                    if !voice.listening { Task { await voice.start() } }
                }
                .onEnded { _ in
                    held = false
                    Task { await send() }
                })
            .accessibilityLabel(voice.listening ? "Stop and send" : "Hold to talk")
            .accessibilityAddTraits(.isButton)
            .overlay(alignment: .bottomLeading) {
                if voice.listening && !voice.transcript.isEmpty {
                    Text(voice.transcript).font(.caption).lineLimit(2).padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .frame(width: 260, alignment: .leading).offset(y: -44).fixedSize(horizontal: false, vertical: true)
                }
            }
            .onChange(of: model.voiceRequested) { _, asked in
                guard asked else { return }
                model.voiceRequested = false
                Task { await voice.start() }
            }
            .onChange(of: voice.problem) { _, p in if let p { model.toast = p } }
    }

    private func send() async {
        let said = await voice.stop()
        guard !said.isEmpty else { return }
        model.log(.box, "voice", ["characters": "\(said.count)"])
        _ = await model.submit(said, source: .app)
    }
}
