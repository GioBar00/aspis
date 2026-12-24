// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// Turns a description into filter rules.
@Observable
@MainActor
final class RuleHelperViewModel {
    var request = ""
    var website = ""
    private(set) var isWorking = false
    private(set) var response: RuleAuthoringResponse?
    let suggestions: RuleSuggestionsViewModel

    @ObservationIgnored private let helper: RuleHelperService

    init(_ services: AppServices) {
        helper = services.ruleHelper
        suggestions = RuleSuggestionsViewModel(services)
    }

    var canSuggest: Bool { !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func suggest() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            response = await helper.suggestRules(for: request, website: website)
            isWorking = false
        }
    }
}

/// Suggests a small exception for a website that does not work with Aspis.
@Observable
@MainActor
final class BreakageAdvisorViewModel {
    var website = ""
    var symptom = ""
    private(set) var isWorking = false
    private(set) var diagnosis: BreakageDiagnosisResponse?
    let suggestions: RuleSuggestionsViewModel

    @ObservationIgnored private let helper: RuleHelperService
    @ObservationIgnored private let dnsShield: DNSShieldService

    init(_ services: AppServices) {
        helper = services.ruleHelper
        dnsShield = services.dnsShield
        suggestions = RuleSuggestionsViewModel(services)
    }

    var recentlyBlocked: Int { dnsShield.snapshot?.recentEntries.count { $0.action == .blocked } ?? 0 }
    var canSuggest: Bool { !website.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func suggest() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            diagnosis = await helper.diagnose(website: website, symptom: symptom, lookups: dnsShield.snapshot?.recentEntries ?? [])
            isWorking = false
        }
    }
}

/// Suggested rules, each with a button to add it, and whether the helper is on at all.
@Observable
@MainActor
final class RuleSuggestionsViewModel {
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    var isHelperOn: Bool { services.settings.configuration.aiSettings.isEnabled }
    var engine: String { services.ruleHelper.engine.title }

    func turnHelperOn() { services.settings.set { $0.aiSettings.isEnabled = true } }

    /// The rules someone has already.
    var ownRules: Set<String> {
        Set(services.settings.configuration.customRulesText.split(whereSeparator: \.isNewline).map(String.init))
    }

    func add(_ suggestions: [ValidatedRuleSuggestion]) { Task { await services.ruleHelper.add(suggestions) } }
}
