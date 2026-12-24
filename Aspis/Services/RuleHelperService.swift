// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import Observation

/// The rule helper. All of it runs on this device.
@Observable
@MainActor
final class RuleHelperService {
    private(set) var readiness = LocalAIReadiness.probe()

    @ObservationIgnored private let settings: LiveSettings
    @ObservationIgnored private let rules: RuleService
    @ObservationIgnored private let assistant = LocalAIAssistant()

    init(settings: LiveSettings, rules: RuleService) {
        self.settings = settings
        self.rules = rules
    }

    var engine: AIInferenceEngineKind { assistant.activeEngineKind(for: settings.configuration.aiSettings) }

    /// Apple Intelligence may have been switched on or off meanwhile.
    func refresh() {
        let current = LocalAIReadiness.probe()
        if readiness != current { readiness = current }
    }

    func suggestRules(for prompt: String, website: String) async -> RuleAuthoringResponse {
        let website = website.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = NaturalLanguageRuleRequest(prompt: prompt, defaultDomain: website.isEmpty ? nil : website)
        return await assistant.generateRules(from: request, settings: settings.configuration.aiSettings)
    }

    /// - Parameter lookups: What the DNS Shield did last, as a hint at what is missing.
    func diagnose(website: String, symptom: String, lookups: [DNSQueryLogEntry]) async -> BreakageDiagnosisResponse {
        let ownRules = settings.configuration.customRulesText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("!") }
        var seen: Set<String> = []
        let blocked = lookups.filter { $0.action == .blocked }.map { $0.domain.lowercased() }.filter { seen.insert($0).inserted }
        let request = BreakageDiagnosisRequest(domain: website, symptom: symptom, recentCustomRules: ownRules, recentBlockedDNSDomains: blocked)
        return await assistant.diagnoseBreakage(request, settings: settings.configuration.aiSettings)
    }

    /// Adds suggestions to the user's own rules, each once.
    func add(_ suggestions: [ValidatedRuleSuggestion]) async {
        let new = suggestions.filter(\.isValid).map { $0.rule.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !new.isEmpty else { return }
        let before = settings.configuration.customRulesText
        guard await settings.save({ $0.addRules(new) }) else { return }
        guard settings.configuration.customRulesText != before else {
            settings.messages[.status] = String(localized: .rulesAlreadyThere)
            return
        }
        await rules.build()
        settings.messages[.status] = String(localized: .rulesAdded)
    }
}

private extension AspisConfiguration {
    mutating func addRules(_ rules: [String]) {
        var known = Set(customRulesText.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) })
        let added = rules.filter { known.insert($0).inserted }
        guard !added.isEmpty else { return }
        usesOwnRules = true // Whoever adds a rule wants it to work.
        if !customRulesText.isEmpty, !customRulesText.hasSuffix("\n") { customRulesText += "\n" }
        customRulesText += added.joined(separator: "\n")
    }
}
