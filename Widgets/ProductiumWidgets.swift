import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

@main
struct ProductiumWidgets: WidgetBundle {
    var body: some Widget {
        NowLiveActivity()
        StreakWidget()
        TodayWidget()
        MoodWidget()
        VoiceWidget()
        if #available(iOSApplicationExtension 18.0, *) {
            StopControl()
            StartNextControl()
            OpenBoxControl()
            VoiceControl()
        }
    }
}

// MARK: - v2.1 §8: the Now activity, only when useful

struct NowLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowAttributes.self) { context in
            NowLockScreen(card: shown(context))
                .padding(16)
                .widgetURL(AppInfo.url("today"))
        } dynamicIsland: { context in
            let card = shown(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: NowLook.symbol(card.kind)).font(.title2).foregroundStyle(NowLook.tint(card.kind))
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if card.hasTimer {
                        NowTimer(card: card).font(.system(.title3, design: .rounded).weight(.semibold)).frame(maxWidth: 100)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(card.title).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let sub = card.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        XPBar(card: card)
                        if card.isTimerCard {
                            CircleControls(buttons: card.buttons, size: 40).frame(maxWidth: .infinity, alignment: .trailing)
                        } else {
                            ControlRow(buttons: card.buttons)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: NowLook.symbol(card.kind)).foregroundStyle(NowLook.tint(card.kind))
            } compactTrailing: {
                if card.hasTimer {
                    NowTimer(card: card).font(.caption.weight(.semibold)).frame(maxWidth: 62)
                }
            } minimal: {
                Image(systemName: NowLook.symbol(card.kind)).foregroundStyle(NowLook.tint(card.kind))
            }
            .widgetURL(AppInfo.url("today"))
        }
    }

    /// Past its stale date the card that comes next shows (class over: Free Now).
    private func shown(_ context: ActivityViewContext<NowAttributes>) -> NowAttributes.Card {
        context.isStale ? (context.state.then ?? context.state.card) : context.state.card
    }
}

private extension NowAttributes.Card {
    var hasTimer: Bool { ends != nil || since != nil }
    /// Running or paused: a big timer with round controls beside it, like the Clock app's timer.
    var isTimerCard: Bool { kind == "running" || kind == "paused" }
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

/// v2.1 §6.2: today's XP toward the goal, filling a minute a minute while the session runs.
private struct XPBar: View {
    let card: NowAttributes.Card

    var body: some View {
        if let before = card.xpBefore, let goal = card.xpGoal, goal > 0, let since = card.since {
            let zero = since.addingTimeInterval(-Double(before) * 60)
            VStack(alignment: .leading, spacing: 3) {
                ProgressView(timerInterval: zero...zero.addingTimeInterval(Double(goal) * 60), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(.blue)
                Text("\(before) XP before this session · goal \(goal) XP").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

enum NowLook {
    static func symbol(_ kind: String) -> String {
        switch kind {
        case "running": return "record.circle"
        case "paused": return "pause.circle"
        case "classEnding": return "bell.badge"
        case "leave": return "figure.walk.departure"
        case "bedtime": return "moon.zzz.fill"
        default: return "play.circle"
        }
    }

    static func tint(_ kind: String) -> Color {
        switch kind {
        case "running": return .orange
        case "bedtime": return .indigo
        default: return .blue
        }
    }

    static func buttonTint(_ button: NowAttributes.Button) -> Color {
        switch button.verb {
        case .done?: return .green
        case .stop?, .no?: return .red
        default: return .orange
        }
    }
}

private struct NowLockScreen: View {
    let card: NowAttributes.Card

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
                }
                Spacer(minLength: 8)
                if card.isTimerCard {
                    CircleControls(buttons: card.buttons)
                } else if card.hasTimer {
                    NowTimer(card: card).font(.system(.title2, design: .rounded).weight(.semibold)).frame(maxWidth: 100)
                }
            }
            XPBar(card: card)
            if !card.isTimerCard { ControlRow(buttons: card.buttons) }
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
                let tint = NowLook.buttonTint(b)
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

/// The card's buttons (Start the top item): up to three, equal width.
private struct ControlRow: View {
    let buttons: [NowAttributes.Button]

    var body: some View {
        if !buttons.isEmpty {
            HStack(spacing: 8) {
                ForEach(buttons.prefix(3), id: \.action) { b in
                    Button(intent: NowActionIntent(action: b.action)) {
                        Label(b.label, systemImage: b.symbol ?? "play.fill").lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 10))
                    .tint(.primary)
                }
            }
            .font(.subheadline.weight(.semibold))
        }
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

/// v2.1 §11.2: say everything that needs doing; opens the app listening.
@available(iOSApplicationExtension 18.0, *)
struct VoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.productium.control.voice") {
            ControlWidgetButton(action: OpenURLIntent(AppInfo.url("voice")!)) { Label("Talk to Productium", systemImage: "mic") }
        }
        .displayName("Talk to Productium")
        .description("Opens Productium listening: say what you did and what's due.")
    }
}
