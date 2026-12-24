// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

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
