// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

public enum SettingsReset: Sendable {
    /// Only what Advanced Mode shows.
    case advanced
    case everything
}

public extension AspisConfiguration {
    /// Whether something is different from the defaults that standard mode does not show.
    var hasAdvancedChanges: Bool {
        var reset = resetting(.advanced)
        // The default until 1.1: whoever updated still has it, and most never chose it.
        if dnsShieldSettings.upstreamPreset == .quad9DoH { reset.dnsShieldSettings.upstreamPreset = .quad9DoH }
        return self != reset
    }

    func resetting(_ reset: SettingsReset) -> AspisConfiguration {
        var result = AspisConfiguration()
        result.derivedState = derivedState
        result.knownLanguages = knownLanguages
        result.set(.ads, isOn: true) // With the lists of these languages, which are no fixed default.
        guard reset == .advanced else { return result }

        // What standard mode shows stays, so everything new is reset unless it is named here.
        result.schemaVersion = schemaVersion
        result.isBlockingOn = isBlockingOn
        for category in ProtectionCategory.allCases {
            result.set(category, isOn: !enabledListIDs.isDisjoint(with: category.recommendedListIDs))
        }
        result.allowlistedDomains = allowlistedDomains
        result.pauseEnds = pauseEnds
        result.websiteExceptions = websiteExceptions
        result.customRulesText = rulesOfHiddenParts
        result.hiddenPartNotes = hiddenPartNotes
        result.updatePolicy.backgroundRefreshEnabled = updatePolicy.backgroundRefreshEnabled
        result.updatePolicy.preferUnmeteredNetwork = updatePolicy.preferUnmeteredNetwork
        result.updatePolicy.checksForNewVersions = updatePolicy.checksForNewVersions
        result.dnsShieldSettings.isEnabled = dnsShieldSettings.isEnabled
        result.interfaceSettings = interfaceSettings
        result.addOns = addOns
        result.pendingRecovery = pendingRecovery
        return result
    }

    /// The own rules without those that hide no part of a website. Unchanged, to the last empty line, if there are none.
    private var rulesOfHiddenParts: String {
        guard !customRulesText.isEmpty else { return "" }
        let hidden = Set(hiddenParts.map(\.rule))
        let lines = customRulesText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let kept = lines.filter { line in
            let rule = line.trimmingCharacters(in: .whitespaces)
            return rule.isEmpty || hidden.contains(rule)
        }
        return kept.count == lines.count ? customRulesText : kept.joined(separator: "\n")
    }
}
