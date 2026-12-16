import SwiftUI
import UniformTypeIdentifiers
import Charts
import ProductiumCore

struct ClaudeSettings: View {
    @Environment(AppModel.self) private var model
    @State private var serverKey = ClaudeClient.shared.apiKey ?? ""

    var body: some View {
        List {
            Section {
                LabeledContent("Server", value: ProductiumServer.host)
                SecureField("API key (cs_…)", text: $serverKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("Server") } footer: {
                Text("The Productium server passes Claude requests on and keeps the leaderboard and a sealed copy of your backups. Your API key is the one you were given.")
            }

            Section {
                SaveAndTest(service: "the server",
                            save: { ClaudeClient.shared.apiKey = serverKey.trimmingCharacters(in: .whitespaces) },
                            verify: { await ClaudeClient.shared.verify() },
                            then: { await model.refreshServerUsage() })
            } footer: {
                Text("Testing uses no tokens.")
            }

            Section {
                LabeledContent("Inbox and Whiteboard", value: model.aiProvider == .deepseek ? DeepSeekAI.title : AIFeature.box.route.title)
                LabeledContent("In the background", value: model.aiProvider == .deepseek ? DeepSeekAI.title
                               : AIFeature.refine.route(hackClub: model.aiProvider == .hackClub).title)
            } header: { Text("Model") } footer: {
                Text("What you type is read at low effort, so it answers quickly. The background model only runs after your task is already saved: a second look at a task's steps and the weekly review. If it's unavailable, what you saved stays as it is.")
            }

            UsageSections()
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Claude")
        .navigationBarTitleDisplayMode(.inline)
        .usageRefresh()
    }
}

struct UsageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { UsageSections() }
                .listStyle(.insetGrouped)
                .navigationTitle("AI Usage")
                .navigationBarTitleDisplayMode(.inline)
                .usageRefresh()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct UsageSections: View {
    var body: some View {
        ProviderSection()
        UsageMeterSection()
        UsageTodaySection()
        UsageBudgetSection()
        ServerUsageSection()
        RecentRequestsSection()
    }
}

/// Today's use against the daily limit, as a ring and the last 7 days' bars.
struct UsageMeterSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cal = model.cal
        let now = Date()
        let ledger = model.state.usage
        let today = ledger.total(on: now, calendar: cal)
        let dollars = model.paysInDollars
        let f = model.usageFraction
        let week = ledger.daily(lastDays: 7, now: now, calendar: cal)
        Section {
            HStack(spacing: 18) {
                ProgressRing(fraction: f, color: Theme.meter(f), lineWidth: 8)
                    .overlay { Text("\(Int((f * 100).rounded()))%").font(.subheadline.weight(.semibold).monospacedDigit()) }
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    BigValue(value: dollars ? dollarsLabel(model.dollarsToday) : tokensLabel(today.counted),
                             unit: dollars ? "spent today" : "output tokens today")
                    Text(dollars ? "of a \(dollarsLabel(model.dailyDollarLimit)) daily limit" : "of a \(tokensLabel(ledger.dailyBudget)) daily budget")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
            if dollars {
                usageChart(ledger.dailyDollars(lastDays: 7, now: now, calendar: cal).map { (day: $0.day, value: $0.dollars) },
                           limit: model.dailyDollarLimit, unit: "Dollars")
            } else {
                usageChart(week.map { (day: $0.day, value: Double($0.tokens)) }, limit: Double(max(1, ledger.dailyBudget)), unit: "Tokens")
            }
        } footer: {
            if dollars {
                Text("What Hack Club AI charges for each request, from its prices and the tokens used. Last 7 days: "
                     + "\(dollarsLabel(ledger.dailyDollars(lastDays: 7, now: now, calendar: cal).reduce(0) { $0 + $1.dollars })).")
            } else {
                Text("Counts the tokens Claude writes, including its hidden thinking. Last 7 days: "
                     + "\(tokensLabel(ledger.total(lastDays: 7, now: now, calendar: cal).counted)).")
            }
        }
    }

    /// The last days' use as bars coloured by how much of the limit each used, the limit dashed.
    private func usageChart(_ days: [(day: Date, value: Double)], limit: Double, unit: String) -> some View {
        Chart {
            ForEach(days, id: \.day) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value(unit, d.value))
                    .foregroundStyle(Theme.meter(d.value / limit).gradient)
                    .cornerRadius(3)
            }
            RuleMark(y: .value("Limit", limit))
                .foregroundStyle(.secondary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
        .frame(height: 120)
        .padding(.vertical, 4)
    }
}

/// Today's use by feature.
struct UsageTodaySection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cal = model.cal
        let now = Date()
        let ledger = model.state.usage
        let dollars = model.paysInDollars
        Section {
            if dollars {
                let parts = ledger.dollarsByFeature(on: now, calendar: cal)
                if parts.isEmpty { Text("No AI used yet today.").foregroundStyle(.secondary) }
                ForEach(parts, id: \.feature) { p in
                    LabeledContent {
                        Text("\(dollarsLabel(p.dollars)) · \(p.requests)×").monospacedDigit()
                    } label: {
                        SettingsLabel(title: p.feature.title, symbol: Theme.symbol(for: p.feature), color: Theme.color(for: p.feature))
                    }
                }
            } else {
                let parts = ledger.byFeature(on: now, calendar: cal)
                if parts.isEmpty { Text("No AI used yet today.").foregroundStyle(.secondary) }
                ForEach(parts, id: \.feature) { p in
                    LabeledContent {
                        Text("\(tokensLabel(p.tokens)) · \(p.requests)×").monospacedDigit()
                    } label: {
                        SettingsLabel(title: p.feature.title, symbol: Theme.symbol(for: p.feature), color: Theme.color(for: p.feature))
                    }
                }
            }
        } header: { Text("Today") }
    }
}

/// The daily limit: dollars on Hack Club AI, an adjustable token budget otherwise.
struct UsageBudgetSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var m = model
        if model.paysInDollars {
            Section {
                LabeledContent("Daily limit", value: dollarsLabel(model.dailyDollarLimit))
            } header: { Text("Budget") } footer: {
                Text(model.aiProvider == .deepseek
                     ? "Once today's \(dollarsLabel(model.dailyDollarLimit)) is spent, the rest of the day runs on Claude."
                     : "Once today's \(dollarsLabel(model.dailyDollarLimit)) is spent, everything that uses AI, the box included, waits until tomorrow.")
            }
        } else {
            Section {
                Stepper(value: $m.state.usage.dailyBudget, in: 1_000...100_000, step: 1_000) {
                    LabeledContent("Daily budget", value: tokensLabel(model.state.usage.dailyBudget))
                }
                Toggle("Pause background AI over budget", isOn: $m.state.usage.pauseBackgroundOverBudget)
            } header: { Text("Budget") } footer: {
                Text("The box always works. Project steps and the weekly note wait until tomorrow once the budget is spent.")
            }

            if model.aiProvider == .server { SubscriptionSection() }
        }
    }
}

/// What the Productium server counted for this key (tokens only).
struct ServerUsageSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.paysInDollars {
            Section {
                if let u = model.serverUsage {
                    LabeledContent("Today (server day, UTC)", value: "\(tokensLabel(u.todayTokens)) · \(u.todayRequests)×")
                    LabeledContent("Last 7 days", value: tokensLabel(u.weekTokens))
                    if let d = u.key?.daily, let r = u.key?.rpm {
                        LabeledContent("Key limits", value: "\(r)/min · \(d)/day")
                    }
                    if let t = u.key?.tokens_daily, t > 0 {
                        LabeledContent("Token limit", value: "\(tokensLabel(u.key?.tokens_today ?? 0)) of \(tokensLabel(t)) today")
                    }
                    if let t = u.key?.tokens_weekly, t > 0 {
                        LabeledContent("Weekly token limit", value: "\(tokensLabel(u.key?.tokens_week ?? 0)) of \(tokensLabel(t))")
                    }
                } else {
                    Text(ClaudeClient.shared.isConfigured ? "Loading…" : "Connect Claude to see the server's count.")
                        .foregroundStyle(.secondary)
                }
            } header: { Text("Server Usage") } footer: {
                Text("Output tokens claude-server counted for this key. Cached answers count there but use no subscription tokens.")
            }
        }
    }
}

/// The last 8 requests, each opening the exact prompt and reply.
struct RecentRequestsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recent = Array(model.state.usage.records.suffix(8).reversed())
        Section {
            ForEach(recent, id: \.at) { r in
                NavigationLink {
                    if let c = model.call(r.callId) { AICallDetailView(call: c) }
                    else { ContentUnavailableView("Not kept", systemImage: "doc.text.magnifyingglass",
                                                  description: Text("This request is older than the saved log, or from before it existed.")) }
                } label: {
                    HStack(spacing: 12) {
                        IconTile(symbol: Theme.symbol(for: r.feature), color: Theme.color(for: r.feature), size: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.feature.title).font(.subheadline)
                            Text("\(r.at.relativeDay.capitalized), \(r.at.hm) · \(r.model)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            if let cost = r.dollars {
                                Text(dollarsLabel(cost)).font(.subheadline.monospacedDigit())
                                Text("\(tokensLabel(r.tokens.counted)) out").font(.caption2).foregroundStyle(.secondary)
                            } else {
                                Text(tokensLabel(r.tokens.counted)).font(.subheadline.monospacedDigit())
                                Text("out").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            NavigationLink {
                AICallListView()
            } label: {
                Text("All Requests")
            }
        } header: { Text("Recent Requests") } footer: {
            Text("Tap one to see the exact prompt that was sent and the reply that came back, failed ones included.")
        }
    }
}

private struct UsageRefresh: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .task { await model.refreshServerUsage() }
            .task {
                while !Task.isCancelled {
                    await model.refreshSubscription()
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                }
            }
            .onChange(of: model.state.usage.dailyBudget) { _, _ in model.save() }
            .onChange(of: model.state.usage.pauseBackgroundOverBudget) { _, _ in model.save() }
    }
}

extension View {
    func usageRefresh() -> some View { modifier(UsageRefresh()) }
}

/// Where Claude runs. Hack Club AI uses the same model, and its budget is dollars, not tokens.
struct ProviderSection: View {
    @Environment(AppModel.self) private var model
    @State private var key = ClaudeClient.shared.hackClubKey ?? ""

    var body: some View {
        @Bindable var m = model
        Section {
            Picker("AI runs on", selection: $m.aiProvider) {
                ForEach(AIProvider.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if model.aiProvider == .hackClub {
                SecureField("Hack Club AI key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SaveAndTest(service: "Hack Club AI",
                            save: { ClaudeClient.shared.hackClubKey = key.trimmingCharacters(in: .whitespacesAndNewlines) },
                            verify: { await ClaudeClient.shared.verifyHackClub() })
                LabeledContent("Model", value: HackClubAI.model(for: AIFeature.box.route.model))
                Link("Hack Club AI docs", destination: HackClubAI.docsURL)
            }
        } header: { Text("Provider") } footer: {
            switch model.aiProvider {
            case .hackClub:
                Text("The same model at the same effort, through ai.hackclub.com. Usage is counted in dollars, up to \(dollarsLabel(HackClubAI.dailyDollars)) a day. Backups and the leaderboard still use the Productium server.")
            case .deepseek:
                Text("DeepSeek does everything Claude does here, through the Productium server's Vercel AI Gateway, with the same API key. Counted in dollars, up to \(dollarsLabel(DeepSeekAI.dailyDollars)) a day; if DeepSeek fails or the day's limit is spent, Claude answers instead.")
            case .server:
                Text("Claude runs through the Productium server, counted in tokens.")
            }
        }
    }
}
