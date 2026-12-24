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
