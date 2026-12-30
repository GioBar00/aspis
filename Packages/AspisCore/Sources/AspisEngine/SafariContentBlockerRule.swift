// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

public import AspisRuleSlots
import Foundation

/// A rule as Safari's content blockers read it.
public struct SafariContentBlockerRule: Codable, Equatable, Sendable, Hashable {
    public struct Trigger: Codable, Equatable, Sendable, Hashable {
        public let urlFilter: String
        public var urlFilterIsCaseSensitive: Bool?
        public var ifDomain: [String]?
        public var unlessDomain: [String]?
        /// Regular expressions for the address of the page. A trigger can have only one of these four conditions.
        public var ifTopURL: [String]?
        public var unlessTopURL: [String]?
        public var resourceType: [String]?
        public var loadType: [String]?
        public var loadContext: [String]?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case urlFilterIsCaseSensitive = "url-filter-is-case-sensitive"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
            case ifTopURL = "if-top-url"
            case unlessTopURL = "unless-top-url"
            case resourceType = "resource-type"
            case loadType = "load-type"
            case loadContext = "load-context"
        }
    }

    public struct Action: Codable, Equatable, Sendable, Hashable {
        public enum ActionType: String, Codable, Equatable, Sendable, Hashable {
            case block = "block"
            case cssDisplayNone = "css-display-none"
            case ignorePreviousRules = "ignore-previous-rules"
        }

        public let type: ActionType
        public var selector: String?
    }

    public let trigger: Trigger
    public let action: Action

    /// Stands in a blocker without rules, because Safari rejects an empty list. It matches nothing.
    public static let inertSentinel = SafariContentBlockerRule(
        trigger: Trigger(urlFilter: "^https?://aspis-noop\\.invalid/"),
        action: Action(type: .block)
    )

    /// `ignore-previous-rules` for everything on the pages of these sites, given as `*example.com`.
    static func exemptingPages(of domains: [String]) -> SafariContentBlockerRule {
        SafariContentBlockerRule(
            trigger: Trigger(urlFilter: ".*", ifDomain: domains),
            action: Action(type: .ignorePreviousRules)
        )
    }

    /// The rule for the paused websites, or nil without any. It has to be the last one of each blocker, to lift all others.
    public static func pausing(on websites: [String]) -> SafariContentBlockerRule? {
        let domains = Set(websites.compactMap(DomainNormalizer.normalizeWebKitDomain)).sorted()
        return domains.isEmpty ? nil : exemptingPages(of: domains)
    }

    /// Hides these parts wherever this rule applies.
    public func hiding(_ selectors: [String]) -> SafariContentBlockerRule {
        SafariContentBlockerRule(trigger: trigger, action: Action(type: .cssDisplayNone, selector: selectors.joined(separator: ", ")))
    }

    /// Follows the blocks that a blocker holds for a full one, and lifts them on the websites where that other blocker does nothing.
    /// It names an address that cannot exist, so that it is there, and can be found, while there is no such website.
    public static func pausingMovedBlocks(of slot: ContentBlockerSlot, on websites: [String]) -> SafariContentBlockerRule {
        SafariContentBlockerRule(
            trigger: Trigger(urlFilter: "^[^:]+:", ifDomain: domains(websites) + ["*moved-\(slot.rawValue).aspis-noop.invalid"]),
            action: Action(type: .ignorePreviousRules)
        )
    }

    /// Names as `if-domain` and `unless-domain` take them, each once and in order. A name that WebKit would refuse is left out, because it
    /// would refuse all rules with it.
    static func domains(_ names: some Collection<String>) -> [String] {
        Set(names.compactMap(DomainNormalizer.ruleScope)).map { "*" + $0 }.sorted()
    }
}

extension SafariContentBlockerRule {
    /// How many bytes the rule takes in the file of a blocker, with the comma after it. Counted, because encoding each rule would take
    /// far longer.
    public var byteCount: Int {
        var size = #"{"action":{"type":""},"trigger":{"url-filter":}},"#.utf8.count + action.type.rawValue.utf8.count + Self.byteCount(of: trigger.urlFilter)
        if let selector = action.selector { size += #""selector":,"#.utf8.count + Self.byteCount(of: selector) }
        if let isCaseSensitive = trigger.urlFilterIsCaseSensitive {
            size += #""url-filter-is-case-sensitive":,"#.utf8.count + (isCaseSensitive ? 4 : 5)
        }
        let lists: [(Trigger.CodingKeys, [String]?)] = [
            (.ifDomain, trigger.ifDomain), (.unlessDomain, trigger.unlessDomain), (.ifTopURL, trigger.ifTopURL), (.unlessTopURL, trigger.unlessTopURL),
            (.resourceType, trigger.resourceType), (.loadType, trigger.loadType), (.loadContext, trigger.loadContext),
        ]
        for case let (key, list?) in lists {
            size += key.rawValue.utf8.count + #""":[],"#.utf8.count + list.reduce(0) { $0 + Self.byteCount(of: $1) } + max(0, list.count - 1)
        }
        return size
    }

    /// The text in quotation marks, with what JSON writes in another way.
    private static func byteCount(of text: String) -> Int {
        text.utf8.reduce(2) { size, byte in
            switch byte {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"), 0x08, 0x09, 0x0A, 0x0C, 0x0D: size + 2
            case ..<0x20: size + 6
            default: size + 1
            }
        }
    }
}
