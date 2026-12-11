import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

@main
struct ProductiumWidgets: WidgetBundle {
    var body: some Widget {
        NowLiveActivity()
        if #available(iOSApplicationExtension 18.0, *) {
            StopControl()
            StartNextControl()
            OpenBoxControl()
        }
    }
}

// MARK: - D5 / v1.3 B: the Now activity on the Lock Screen and in the Dynamic Island

struct NowLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowAttributes.self) { context in
            NowLockScreen(card: shown(context), rings: context.state.rings, busy: context.state.busy, streak: context.state.streak)
                .padding(16)
                .widgetURL(link(shown(context)))
        } dynamicIsland: { context in
            let card = shown(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: NowLook.symbol(card.kind)).font(.title2).foregroundStyle(NowLook.tint(card.kind))
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if card.showsTimer {
                        NowTimer(card: card).font(.system(.title3, design: .rounded).weight(.semibold)).frame(maxWidth: 100)
                    } else if let r = context.state.rings {
                        MiniRings(rings: r).frame(width: 28, height: 28)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(card.title).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let sub = card.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        if card.isTimerCard {
                            CircleControls(buttons: card.buttons, size: 40).frame(maxWidth: .infinity, alignment: .trailing)
                        } else if card.mood == true {
                            MoodButtons()
                        } else {
                            ControlRow(card: card)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: NowLook.symbol(card.kind)).foregroundStyle(NowLook.tint(card.kind))
            } compactTrailing: {
                if card.hasTimer {
                    NowTimer(card: card).font(.caption.weight(.semibold)).frame(maxWidth: 62)
                } else if card.kind == "paused" {
                    Image(systemName: "pause.fill").accessibilityLabel("Paused")
                } else if let r = context.state.rings {
                    MiniRings(rings: r).frame(width: 18, height: 18)
                }
            } minimal: {
                Image(systemName: NowLook.symbol(card.kind)).foregroundStyle(NowLook.tint(card.kind))
            }
            .widgetURL(link(card))
        }
    }

    /// Past its stale date the card that comes next shows (School ended: "What are you doing?").
    private func shown(_ context: ActivityViewContext<NowAttributes>) -> NowAttributes.Card {
        context.isStale ? (context.state.then ?? context.state.card) : context.state.card
    }

    /// Tapping the activity answers in the app what its buttons can't.
    private func link(_ card: NowAttributes.Card) -> URL? {
        AppInfo.url(card.kind == "question" ? "question" : card.kind == "untracked" ? "box" : "today")
    }
}

private extension NowAttributes.Card {
    var hasTimer: Bool { ends != nil || since != nil }
    /// Running or paused: a big timer with round controls beside it, like the Clock app's timer.
    var isTimerCard: Bool { kind == "running" || kind == "paused" }
    var showsTimer: Bool { hasTimer && (kind == "running" || ends != nil) }
}

private struct NowTimer: View {
    let card: NowAttributes.Card
    var alignment: TextAlignment = .trailing

    var body: some View {
        Group {
            if let end = card.ends {
                Text(timerInterval: min(card.since ?? Date(), end)...end, countsDown: true)
            } else if let start = card.since {
                Text(timerInterval: start...Date.distantFuture, countsDown: false)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(alignment)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
}

enum NowLook {
    static func symbol(_ kind: String) -> String {
        switch kind {
        case "running": return "record.circle"
        case "paused": return "pause.circle"
        case "question": return "questionmark.bubble"
        case "untracked": return "questionmark.circle"
        case "assumed": return "checkmark.circle.badge.questionmark"
        case "auto": return "sensor.tag.radiowaves.forward"
        default: return "list.bullet"
        }
    }

    static func tint(_ kind: String) -> Color {
        switch kind {
        case "running": return .orange
        case "question": return .purple
        case "untracked": return .orange
        default: return .blue
        }
    }

    static func buttonTint(_ action: String) -> Color {
        if action.hasPrefix("done") { return .green }
        if action == "stop" || action.hasPrefix("no:") { return .red }
        return .orange
    }
}

private struct NowLockScreen: View {
    let card: NowAttributes.Card
    let rings: NowAttributes.Rings?
    let busy: String?
    let streak: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Label {
                        Text(card.title).lineLimit(card.isTimerCard ? 1 : 2)
                    } icon: {
                        Image(systemName: NowLook.symbol(card.kind)).foregroundStyle(NowLook.tint(card.kind))
                    }
                    .font(card.isTimerCard ? .subheadline.weight(.semibold) : .headline)
                    if card.isTimerCard && card.hasTimer {
                        NowTimer(card: card, alignment: .leading)
                            .font(.system(size: 36, weight: .semibold, design: .rounded))
                            .foregroundStyle(NowLook.tint(card.kind))
                    }
                    if let sub = card.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    if let d = card.detail { Text(d).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    if let busy { Text(busy).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                trailing
            }
            if !card.isTimerCard && card.mood != true { ControlRow(card: card) }
        }
    }

    @ViewBuilder private var trailing: some View {
        if card.isTimerCard {
            CircleControls(buttons: card.buttons)
        } else if card.showsTimer {
            NowTimer(card: card).font(.system(.title2, design: .rounded).weight(.semibold)).frame(maxWidth: 100)
        } else if card.mood == true {
            MoodButtons()
        } else if let rings {
            VStack(spacing: 4) {
                MiniRings(rings: rings).frame(width: 36, height: 36)
                    .accessibilityLabel("Work \(rings.workLabel), tracked \(rings.trackedLabel), limit \(rings.limitLabel)")
                if let streak {
                    Label("\(streak)", systemImage: "flame.fill").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                        .accessibilityLabel("\(streak)-day streak")
                }
            }
        }
    }
}

/// Pause, Done and Stop as round icon buttons.
private struct CircleControls: View {
    let buttons: [NowAttributes.Button]
    var size: CGFloat = 46

    var body: some View {
        HStack(spacing: 10) {
            ForEach(buttons, id: \.action) { b in
                let tint = NowLook.buttonTint(b.action)
                Button(intent: NowActionIntent(action: b.action)) {
                    Image(systemName: b.symbol ?? "circle")
                        .font(.system(size: size * 0.38, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: size, height: size)
                        .background(tint.opacity(0.22), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(b.label)
            }
        }
    }
}

/// The card's answers, or things to start: up to three, equal width.
private struct ControlRow: View {
    let card: NowAttributes.Card

    var body: some View {
        let buttons = card.buttons.isEmpty ? (card.starts ?? []) : card.buttons
        if !buttons.isEmpty {
            HStack(spacing: 8) {
                ForEach(buttons.prefix(3), id: \.action) { b in
                    Button(intent: NowActionIntent(action: b.action)) {
                        Text(b.label).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 10))
                    .tint(.primary)
                    .accessibilityLabel(b.action.hasPrefix("start:") || b.action.hasPrefix("task:") ? "Start \(b.label)" : b.label)
                }
            }
            .font(.subheadline.weight(.semibold))
        }
    }
}

/// v1.7.6: how are you feeling, in one tap (logged as 1, 3 or 5).
private struct MoodButtons: View {
    var body: some View {
        HStack(spacing: 4) {
            ForEach([(1, "😔", "Rough"), (3, "😐", "Okay"), (5, "😊", "Good")], id: \.0) { m in
                Button(intent: NowActionIntent(action: "mood:\(m.0)")) { Text(m.1).font(.title3) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .controlSize(.small)
                    .tint(.primary)
                    .accessibilityLabel("Mood: \(m.2)")
            }
        }
    }
}

/// D2: the three rings, small (Work blue, Tracked green, Limit teal → red).
struct MiniRings: View {
    let rings: NowAttributes.Rings

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height)
            let line = w * 0.13
            ZStack {
                ring(rings.work, Color(red: 0.98, green: 0.07, blue: 0.31), w, line)
                ring(rings.tracked, Color(red: 0.45, green: 0.85, blue: 0.0), w - 2.2 * line, line)
                ring(rings.limit, rings.limit >= 1 ? .red : Color(red: 0.0, green: 0.78, blue: 0.9), w - 4.4 * line, line)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    private func ring(_ p: Double, _ c: Color, _ size: CGFloat, _ line: CGFloat) -> some View {
        ZStack {
            Circle().stroke(c.opacity(0.25), lineWidth: line)
            Circle().trim(from: 0, to: min(1, max(0.001, p)))
                .stroke(c, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: max(1, size), height: max(1, size))
    }
}

// MARK: - M10: Control Center, Lock Screen and Action button controls

@available(iOSApplicationExtension 18.0, *)
struct StopControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.productium.control.stop") {
            ControlWidgetButton(action: StopActivityIntent()) { Label("Stop tracking", systemImage: "stop.circle") }
        }
        .displayName("Stop tracking")
        .description("Stops whatever Productium is tracking.")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct StartNextControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.productium.control.start") {
            ControlWidgetButton(action: StartFocusIntent()) { Label("Start next", systemImage: "play.circle") }
        }
        .displayName("Start next")
        .description("Starts the block that's on now, or the next one.")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct OpenBoxControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.productium.control.box") {
            ControlWidgetButton(action: OpenURLIntent(AppInfo.url("box")!)) {
                Label("Tell Productium", systemImage: "text.bubble")
            }
        }
        .displayName("Tell Productium")
        .description("Opens Productium on the box.")
    }
}
