// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Foundation

/// A part of a website that someone hid with the picker in Safari: a rule of their own that only hides one
/// selector on one website.
public struct HiddenPart: Identifiable, Equatable, Sendable {
    public let rule: String
    public let website: String
    public let selector: String
    public let kind: HiddenPartNote.Kind
    /// What it was. Unknown for what was hidden on another device, by a rule someone wrote, or before Aspis remembered it.
    public let note: HiddenPartNote?
    /// Counts the parts of this kind on its website, the first that was hidden as 1.
    let number: Int

    public var id: String { rule }
}

/// A website with everything someone hid on it.
public struct HiddenWebsite: Identifiable, Equatable, Sendable {
    public let website: String
    public fileprivate(set) var parts: [HiddenPart]

    public var id: String { website }
}

public extension AspisConfiguration {
    /// The newest first.
    var hiddenParts: [HiddenPart] {
        guard !customRulesText.isEmpty else { return [] }
        var seen: Set<String> = [], numbers: [[String]: Int] = [:]
        return FilterParser().parse(customRulesText, listID: ParsedFilterList.ownRulesID, slot: .custom).cosmeticRules
            .filter { rule in
                !rule.isException && rule.includeDomains.count == 1 && rule.excludeDomains.isEmpty
                    && rule.entities == .none && seen.insert(rule.raw).inserted
            }
            .map { rule in
                let website = rule.includeDomains[0]
                let note = hiddenPartNotes[rule.raw], kind = note?.kind ?? SelectorName.kind(of: rule.selector)
                let number = numbers[[website, kind.rawValue], default: 0] + 1
                numbers[[website, kind.rawValue]] = number
                return HiddenPart(rule: rule.raw, website: website, selector: rule.selector, kind: kind, note: note, number: number)
            }
            .reversed()
    }

    /// The website where something was hidden last comes first.
    var hiddenWebsites: [HiddenWebsite] {
        hiddenParts.reduce(into: []) { websites, part in
            if let index = websites.firstIndex(where: { $0.website == part.website }) {
                websites[index].parts.append(part)
            } else {
                websites.append(HiddenWebsite(website: part.website, parts: [part]))
            }
        }
    }

    /// The parts hidden on a page of this host, which include those of its parent domains.
    func hiddenParts(on host: String) -> [HiddenPart] {
        hiddenParts.filter { DomainNormalizer.domain(host, matchesScope: $0.website) }
    }

    mutating func showAgain(_ parts: [HiddenPart]) {
        let rules = Set(parts.map(\.rule))
        customRulesText = customRulesText
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .filter { !rules.contains($0.trimmingCharacters(in: .whitespaces)) }
            .joined(separator: "\n")
    }
}
