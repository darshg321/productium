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
            NowLockScreen(card: shown(context), rings: context.state.rings, busy: context.state.busy)
                .padding(16)
        } dynamicIsland: { context in
            let card = shown(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(card.title, systemImage: NowLook.symbol(card.kind)).font(.headline).lineLimit(2)
                        HStack {
                            if let sub = card.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer(minLength: 4)
                            if card.hasTimer {
                                NowTimer(card: card).font(.caption).frame(maxWidth: 90)
                            } else if card.mood == true {
                                MoodButtons()
                            } else if let r = context.state.rings {
                                MiniRings(rings: r).frame(width: 28, height: 28)
                            }
                        }
                        if let d = card.detail { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        if let busy = context.state.busy { BusyLine(text: busy) }
                        NowButtons(card: card)
                        StartRow(starts: card.starts ?? [])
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
            .widgetURL(AppInfo.url("today"))
        }
    }

    /// Past its stale date the card that comes next shows (School ended: "What are you doing?").
    private func shown(_ context: ActivityViewContext<NowAttributes>) -> NowAttributes.Card {
        context.isStale ? (context.state.then ?? context.state.card) : context.state.card
    }
}

private extension NowAttributes.Card {
    var hasTimer: Bool { ends != nil || since != nil }
}

private struct NowTimer: View {
    let card: NowAttributes.Card

    var body: some View {
        Group {
            if let end = card.ends {
                Text(timerInterval: min(card.since ?? Date(), end)...end, countsDown: true)
            } else if let start = card.since {
                Text(timerInterval: start...Date.distantFuture, countsDown: false)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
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
}

private struct NowLockScreen: View {
    let card: NowAttributes.Card
    let rings: NowAttributes.Rings?
    let busy: String?

    /// v1.7.6: title, subtitle and the timer share one row so a second row of starts fits in the 160 pt card.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let busy { BusyLine(text: busy) }
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: NowLook.symbol(card.kind))
                    .font(.title2)
                    .foregroundStyle(NowLook.tint(card.kind))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title).font(.headline).lineLimit(2)
                    if let sub = card.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    if let d = card.detail { Text(d).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if card.hasTimer && (card.kind == "running" || card.ends != nil) {
                    NowTimer(card: card)
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .frame(maxWidth: 100)
                } else if card.mood == true {
                    MoodButtons()
                } else if let rings {
                    MiniRings(rings: rings).frame(width: 36, height: 36)
                        .accessibilityLabel("Work \(rings.workLabel), tracked \(rings.trackedLabel), limit \(rings.limitLabel)")
                }
            }
            NowButtons(card: card)
            StartRow(starts: card.starts ?? [])
        }
    }
}

/// v1.7.6: other things to start or switch to, one tap each.
private struct StartRow: View {
    let starts: [NowAttributes.Button]

    var body: some View {
        if !starts.isEmpty {
            HStack(spacing: 6) {
                ForEach(starts, id: \.action) { b in
                    Button(intent: NowActionIntent(action: b.action)) {
                        if let s = b.symbol { Label(b.label, systemImage: s).lineLimit(1) } else { Text(b.label).lineLimit(1) }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(.primary)
                    .accessibilityLabel("Start \(b.label)")
                }
            }
            .font(.caption.weight(.semibold))
            .minimumScaleFactor(0.8)
        }
    }
}

/// Claude is working in the background (sorting categories, the weekly note).
private struct BusyLine: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "sparkles").font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
    }
}

private struct NowButtons: View {
    let card: NowAttributes.Card

    var body: some View {
        if !card.buttons.isEmpty || card.other {
            HStack(spacing: 6) {
                ForEach(card.buttons, id: \.action) { b in
                    Button(intent: NowActionIntent(action: b.action)) {
                        if let s = b.symbol, card.buttons.count >= 4 { Image(systemName: s).accessibilityLabel(b.label) }
                        else if let s = b.symbol { Label(b.label, systemImage: s).lineLimit(1) } else { Text(b.label).lineLimit(1) }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(b.action == "stop" ? .red : .primary)
                }
                if card.other {
                    Link(destination: AppInfo.url(card.kind == "question" ? "question" : "box")!) {
                        Label("Other", systemImage: "text.bubble").lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.primary)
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
