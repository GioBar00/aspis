// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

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
    static func pausing(on websites: [String]) -> SafariContentBlockerRule? {
        let domains = Set(websites.compactMap(DomainNormalizer.normalizeWebKitDomain)).sorted()
        return domains.isEmpty ? nil : exemptingPages(of: domains)
    }

    /// Names as `if-domain` and `unless-domain` take them, each once and in order. A name that WebKit would refuse is left out, because it
    /// would refuse all rules with it.
    static func domains(_ names: some Collection<String>) -> [String] {
        Set(names.compactMap(DomainNormalizer.ruleScope)).map { "*" + $0 }.sorted()
    }
}
