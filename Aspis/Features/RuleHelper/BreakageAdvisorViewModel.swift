// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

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
