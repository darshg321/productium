import Foundation
import SwiftUI
import Observation
import UserNotifications
import ProductiumCore

extension AppModel {
    func recordUsage(_ feature: AIFeature, model: String, tokens: TokenCount, callId: UUID? = nil) {
        state.usage.record(UsageRecord(at: Date(), feature: feature, model: model, tokens: tokens, callId: callId))
        commit(.save)
    }

    func logCall(_ call: AICall) {
        if call.feature == .box { lastBoxCall = (call.id, call.at, call.ok) }
        do {
            try CallLogStore.append(call)
            callLogRevision &+= 1
        } catch {
            log(.storage, "call_log_write_failed", level: .error, ["error": error.localizedDescription])
        }
    }

    func loadCallLog() async -> AICallLog {
        await Task.detached(priority: .utility) { CallLogStore.load() }.value
    }

    func replaceCallLog(_ log: AICallLog) {
        do {
            try CallLogStore.replace(log)
            lastBoxCall = nil
            callLogRevision &+= 1
        } catch {
            self.log(.storage, "call_log_write_failed", level: .error, ["error": error.localizedDescription])
        }
    }

    func clearCallLog() { replaceCallLog(AICallLog()) }

    func call(_ id: UUID?) -> AICall? { id.flatMap(CallLogStore.call) }

    func refreshSubscription() async {
        guard ClaudeClient.shared.serverConfigured else { return }
        if let s = await ClaudeClient.shared.subscription() { subscription = s }
    }

    func aiAllowed(_ feature: AIFeature) -> Bool {
        guard ClaudeClient.shared.isConfigured, activeServerReset == nil else { return false }
        // Past DeepSeek's daily dollars, calls go to Claude, which keeps its token budget.
        if aiProvider == .deepseek { return !overDollarLimit || state.usage.allows(feature, now: Date(), calendar: cal) }
        if paysInDollars { return !overDollarLimit }
        return state.usage.allows(feature, now: Date(), calendar: cal)
    }

    /// v1.7.4: on Hack Club AI the budget is $1 a day of what the calls cost, not tokens.
    var paysInDollars: Bool { aiProvider != .server }
    var dollarsToday: Double { state.usage.dollars(on: Date(), calendar: cal) }
    var dailyDollarLimit: Double { aiProvider == .deepseek ? DeepSeekAI.dailyDollars : HackClubAI.dailyDollars }
    var overDollarLimit: Bool { dollarsToday >= dailyDollarLimit }

    var tokensToday: Int { state.usage.total(on: Date(), calendar: cal).counted }
    var usageFraction: Double {
        paysInDollars ? dollarsToday / dailyDollarLimit : state.usage.fractionUsed(now: Date(), calendar: cal)
    }
    /// Today's use, as the meter shows it: dollars on Hack Club AI, output tokens on the server.
    var usageLabel: String { paysInDollars ? dollarsLabel(dollarsToday) : tokensLabel(tokensToday) }

    func refreshServerUsage() async {
        guard ClaudeClient.shared.serverConfigured else { return }
        if let u = await ClaudeClient.shared.usage() { serverUsage = u }
    }
}
