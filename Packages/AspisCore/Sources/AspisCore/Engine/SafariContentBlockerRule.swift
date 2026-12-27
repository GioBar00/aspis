// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Single Safari Content Blocker JSON rule (`trigger` + `action`).
public struct SafariContentBlockerRule: Codable, Equatable, Sendable, Hashable {
    public struct Trigger: Codable, Equatable, Sendable, Hashable {
        public let urlFilter: String
        public var urlFilterIsCaseSensitive: Bool?
        public var ifDomain: [String]?
        public var unlessDomain: [String]?
        public var resourceType: [String]?
        public var loadType: [String]?
        public var loadContext: [String]?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case urlFilterIsCaseSensitive = "url-filter-is-case-sensitive"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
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

    /// Inert sentinel rule emitted when a slot has zero active rules, since WebKit rejects empty `[]`.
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
}
