import SwiftUI
import WidgetKit
import AppIntents

// v2.1 §7: Home and Lock Screen widgets. Streak and Today read the app's snapshot in the App Group (`WidgetSnapshot`);
// without one they say to open the app. Mood needs no data: its buttons run in the app (`NowActionIntent`).

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct SnapshotProvider: TimelineProvider {
    static let sample = WidgetSnapshot(at: Date(), streak: 12, litToday: true, perfect: true, freezes: 1, xpToday: 42, xpGoal: 60,
                                       top: .init(id: UUID(), title: "Chem lab report", minutes: 40), running: nil, mood: nil)

    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? Self.sample : WidgetSnapshot.read()))
    }

    /// Now, and from midnight (today not lit yet), so it changes without the app running.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let now = Date(), s = WidgetSnapshot.read()
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        let entries = [SnapshotEntry(date: now, snapshot: s?.on(now)), SnapshotEntry(date: midnight, snapshot: s?.on(midnight))]
        completion(Timeline(entries: entries, policy: .after(midnight.addingTimeInterval(60))))
    }
}

private struct OpenApp: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "flame").font(.title2)
            Text("Open Productium").font(.caption2).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
    }
}

private func flameColor(_ s: WidgetSnapshot) -> Color { s.litToday ? (s.perfect ? .yellow : .orange) : .secondary }

// MARK: Streak

struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.productium.widget.streak", provider: SnapshotProvider()) { entry in
            StreakView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(AppInfo.url("today"))
        }
        .configurationDisplayName("Streak")
        .description("Your streak, and whether today is lit.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct StreakView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?

    var body: some View {
        if let s = snapshot {
            switch family {
            case .accessoryCircular:
                VStack(spacing: 0) {
                    Image(systemName: s.litToday ? "flame.fill" : "flame").font(.title3)
                    Text("\(s.streak)").font(.headline.weight(.bold))
                }
                .widgetAccentable()
            case .accessoryInline:
                Label("\(s.streak) days · \(s.litToday ? "lit" : "not lit yet")", systemImage: s.litToday ? "flame.fill" : "flame")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Label("\(s.streak) day streak", systemImage: s.litToday ? "flame.fill" : "flame").font(.headline).widgetAccentable()
                    Text(s.litToday ? "Lit today · \(s.xpToday) XP" : "15 min of work lights it").font(.caption)
                }
            default:
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "flame.fill").font(.system(size: 36)).foregroundStyle(flameColor(s))
                    Text("\(s.streak)").font(.system(size: 40, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                    Text(s.litToday ? "Lit today" : "Not lit yet").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            OpenApp()
        }
    }
}

// MARK: Today

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.productium.widget.today", provider: SnapshotProvider()) { entry in
            TodayWidgetView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(AppInfo.url("today"))
        }
        .configurationDisplayName("Today")
        .description("Today's XP against your goal, and the top of the queue with Start.")
        .supportedFamilies([.systemMedium, .systemSmall])
    }
}

private struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?

    var body: some View {
        if let s = snapshot {
            HStack(spacing: 14) {
                if family == .systemMedium { ring(s) }
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(s.streak)", systemImage: "flame.fill").font(.caption.weight(.semibold)).foregroundStyle(flameColor(s))
                    if let r = s.running {
                        Text(r.title).font(.headline).lineLimit(1)
                        Text(timerInterval: r.since...Date.distantFuture, countsDown: false).font(.title3.monospacedDigit().weight(.semibold))
                        Button(intent: NowActionIntent(action: "stop")) { Label("Stop", systemImage: "stop.fill") }
                            .tint(.red).font(.caption.weight(.semibold))
                    } else if let top = s.top {
                        Text(top.title).font(.headline).lineLimit(2)
                        Text("\(top.minutes) min in the queue").font(.caption).foregroundStyle(.secondary)
                        Button(intent: NowActionIntent(action: "task:\(top.id.uuidString)")) { Label("Start", systemImage: "play.fill") }
                            .tint(.blue).font(.caption.weight(.semibold))
                    } else {
                        Text(s.xpToday >= s.xpGoal ? "Goal met" : "\(s.xpToday) of \(s.xpGoal) XP").font(.headline)
                        Text("Nothing left in the queue").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            OpenApp()
        }
    }

    private func ring(_ s: WidgetSnapshot) -> some View {
        let p = s.xpGoal > 0 ? min(1, Double(s.xpToday) / Double(s.xpGoal)) : 0
        return ZStack {
            Circle().stroke(Color.blue.opacity(0.2), lineWidth: 9)
            Circle().trim(from: 0, to: max(0.001, p)).stroke(s.xpToday >= s.xpGoal ? Color.green : Color.blue,
                                                             style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(s.xpToday)").font(.title3.weight(.bold))
                Text("/\(s.xpGoal) XP").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(width: 84, height: 84)
    }
}

// MARK: Mood

/// Mirrors ProductiumCore's `MoodQuadrant` (rawValue, emoji, title).
private let quadrants: [(raw: String, emoji: String, title: String)] = [
    ("stressed", "😣", "Stressed"), ("excited", "😄", "Energized"), ("drained", "😩", "Drained"), ("calm", "🙂", "Calm"),
]

struct MoodWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.productium.widget.mood", provider: SnapshotProvider()) { entry in
            MoodWidgetView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Mood")
        .description("How you feel in one tap, without opening the app.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

private struct MoodWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot?

    var body: some View {
        if family == .accessoryRectangular {
            HStack(spacing: 4) {
                ForEach(quadrants, id: \.raw) { q in
                    Button(intent: NowActionIntent(action: "mood:\(q.raw)")) { Text(q.emoji).font(.title3) }.buttonStyle(.plain)
                        .accessibilityLabel(q.title)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(snapshot?.mood.map { "Today \($0)" } ?? "How are you?").font(.caption.weight(.semibold))
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow { cell(quadrants[0]); cell(quadrants[1]) }
                    GridRow { cell(quadrants[2]); cell(quadrants[3]) }
                }
            }
        }
    }

    private func cell(_ q: (raw: String, emoji: String, title: String)) -> some View {
        Button(intent: NowActionIntent(action: "mood:\(q.raw)")) {
            Text(q.emoji).font(.title2).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityLabel(q.title)
    }
}

// MARK: Voice

/// v2.1 §11.2: a mic on the Home or Lock Screen; opens the app listening.
struct VoiceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "app.productium.widget.voice", provider: SnapshotProvider()) { _ in
            VoiceWidgetView()
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(AppInfo.url("voice"))
        }
        .configurationDisplayName("Talk to Productium")
        .description("Say what you did and what's due.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

private struct VoiceWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .accessoryCircular {
            ZStack { AccessoryWidgetBackground(); Image(systemName: "mic.fill").font(.title2) }.widgetAccentable()
        } else {
            VStack(spacing: 8) {
                Image(systemName: "mic.circle.fill").font(.system(size: 44)).foregroundStyle(.tint)
                Text("Talk").font(.headline)
            }
        }
    }
}
