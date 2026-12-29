// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A part of a website that someone hid with the picker in Safari: a rule of their own that only hides one
/// selector on one website.
public struct HiddenPart: Identifiable, Equatable, Sendable {
    public let rule: String
    public let website: String
    public let selector: String

    public var id: String { rule }
}

public extension AspisConfiguration {
    /// The newest first.
    var hiddenParts: [HiddenPart] {
        guard !customRulesText.isEmpty else { return [] }
        var seen: Set<String> = []
        return FilterParser().parse(customRulesText, listID: ParsedFilterList.ownRulesID, slot: .custom).cosmeticRules
            .filter { rule in
                !rule.isException && rule.includeDomains.count == 1 && rule.excludeDomains.isEmpty
                    && rule.entities == .none && seen.insert(rule.raw).inserted
            }
            .map { HiddenPart(rule: $0.raw, website: $0.includeDomains[0], selector: $0.selector) }
            .reversed()
    }

    /// The parts hidden on a page of this host, which include those of its parent domains.
    func hiddenParts(on host: String) -> [HiddenPart] {
        hiddenParts.filter { DomainNormalizer.domain(host, matchesScope: $0.website) }
    }

    mutating func showAgain(_ part: HiddenPart) {
        customRulesText = customRulesText
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .filter { $0.trimmingCharacters(in: .whitespaces) != part.rule }
            .joined(separator: "\n")
    }
}
