// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

public extension AspisConfiguration {
    /// Each own rule, as it stands in the text.
    internal var ownRuleLines: [String] { customRulesText.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) } }

    /// Adds rules to the user's own, each once, and turns those on: whoever adds a rule wants it to work.
    /// Returns whether any of them was new.
    @discardableResult
    mutating func addOwnRules(_ rules: [String]) -> Bool {
        usesOwnRules = true
        var known = Set(ownRuleLines)
        let new = rules.filter { known.insert($0).inserted }
        guard !new.isEmpty else { return false }
        if !customRulesText.isEmpty, !customRulesText.hasSuffix("\n") { customRulesText += "\n" }
        customRulesText += new.joined(separator: "\n")
        return true
    }
}
