// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

// What the scripts of Aspis: Extra get. A changed name here has to change there, too.

public struct CompiledScriptletInvocation: Codable, Equatable, Sendable, Hashable {
    public let name: String
    public let args: [String]
    public var excludedDomains: [String]?
}

public struct CompiledProceduralStep: Codable, Equatable, Sendable, Hashable {
    public let op: String
    public let arg: String
    /// For `has` and `not`: selectors with steps of their own, which begin at the element. Any of them has to match.
    public let inner: [CompiledProceduralChain]?

    init(op: String, arg: String = "", inner: [CompiledProceduralChain]? = nil) {
        self.op = op
        self.arg = arg
        self.inner = inner
    }
}

/// What to look for in the page, and the steps that follow. Inside a step, an empty selector stands for the element itself.
public struct CompiledProceduralChain: Codable, Equatable, Sendable, Hashable {
    public let baseSelector: String
    public let steps: [CompiledProceduralStep]
}

public struct CompiledProceduralRule: Codable, Equatable, Sendable, Hashable {
    /// The rule without its websites, for the log. A list names up to 800 of them in one rule, and it is stored for each.
    public let raw: String
    public let baseSelector: String
    public let steps: [CompiledProceduralStep]
    public var excludedDomains: [String]?
}

/// Manifest V3 `declarativeNetRequest` rule JSON compatible with Safari Web Extensions.
public struct DNRRule: Codable, Equatable, Sendable, Hashable {
    public struct Action: Codable, Equatable, Sendable, Hashable {
        public struct Redirect: Codable, Equatable, Sendable, Hashable {
            public struct Transform: Codable, Equatable, Sendable, Hashable {
                public struct QueryTransform: Codable, Equatable, Sendable, Hashable {
                    public let removeParams: [String]
                }
                public let queryTransform: QueryTransform
            }
            public let transform: Transform
        }
        public let type: String
        public var redirect: Redirect?

        static func removingParams(_ params: [String]) -> Action {
            Action(type: "redirect", redirect: .init(transform: .init(queryTransform: .init(removeParams: params))))
        }
    }

    public struct Condition: Codable, Equatable, Sendable, Hashable {
        public var urlFilter: String?
        public var requestDomains: [String]?
        public var excludedRequestDomains: [String]?
        public var initiatorDomains: [String]?
        public var excludedInitiatorDomains: [String]?
        public var domainType: String?
        public var resourceTypes: [String] = ["main_frame", "sub_frame"]
    }

    public let id: Int
    public let priority: Int
    public let action: Action
    public var condition: Condition
}

extension DNRRule {
    /// The rules that leave all links to and from these websites alone.
    ///
    /// Never write such websites into each rule instead: Safari makes one more rule of its own for every website in every rule. With the
    /// longest lists it then needs gigabytes of memory, until it crashes.
    static func sparing(_ websites: some Collection<String>) -> [DNRRule] {
        guard !websites.isEmpty else { return [] }
        let sorted = websites.sorted()
        let types = ["main_frame", "sub_frame", "script", "image", "stylesheet", "font", "xmlhttprequest", "media", "ping", "websocket", "other"]
        return [
            Condition(requestDomains: sorted, resourceTypes: types), Condition(initiatorDomains: sorted, resourceTypes: types),
        ].enumerated().map { index, condition in
            DNRRule(
                id: WebExtensionCompiler.firstSparingDNRRuleID + index, priority: WebExtensionCompiler.removeParamDNRPriority + 1,
                action: Action(type: "allow"), condition: condition
            )
        }
    }

    /// The websites that this rule spares, or nil if it removes something.
    var sparedWebsites: [String]? { action.type == "allow" ? condition.requestDomains ?? condition.initiatorDomains : nil }
}

/// All rules of Aspis: Extra, as its scripts read them from `web-extension-rules.json` in the App Group.
public struct WebExtensionRuleBundle: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int = Self.currentSchemaVersion
    public var generatedAt: Date = .now
    /// Of the rules alone, without the date and the counts.
    public private(set) var sha256: String = ""
    /// Domain or entity (`google.*`) -> scriptlets (matches apex and subdomains during extension lookup).
    public let scriptletsByDomain: [String: [CompiledScriptletInvocation]]
    /// Domain or entity -> procedural cosmetic rules.
    public private(set) var proceduralByDomain: [String: [CompiledProceduralRule]]
    /// Global procedural rules (applied to all domains except `excludedDomains`).
    public private(set) var globalProcedural: [CompiledProceduralRule]
    /// Domain or entity -> buttons to click. Nil in a bundle that an earlier version of Aspis wrote.
    public let clicksByDomain: [String: [ClickRule]]?
    /// Tracking pages to skip. Nil in a bundle that an earlier version of Aspis wrote.
    public let skipRules: [SkipRule]?
    /// MV3 declarativeNetRequest `$removeparam` tracking cleanup rules.
    public private(set) var dnrRemoveParamRules: [DNRRule]
    /// For the app's pages, so that they need not count.
    public let activeScriptletCount: Int
    public let unsupportedScriptletCount: Int
    public private(set) var activeProceduralCount: Int
    public let dnrRuleCount: Int

    /// The host and its parent domains, as the extension looks them up (`domainSuffixes` in `background/state.js`).
    static func domainSuffixes(of host: String) -> [String] {
        let parts = host.split(separator: ".")
        return parts.indices.map { parts[$0...].joined(separator: ".") }
    }

    /// The bundle after the paused websites changed. Reading the lists again would take more memory than iOS gives the extension.
    public func patchingAllowlist(
        oldAllowlist: [String],
        newAllowlist: [String],
        now: Date = .now
    ) -> WebExtensionRuleBundle {
        let normalized = { DomainNormalizer.normalizeDomain($0, stripSchemeAndPath: true, allowIPv4: true) }
        let old = Set(oldAllowlist.compactMap(normalized))
        let new = Set(newAllowlist.compactMap(normalized))
        let spared = Set(dnrRemoveParamRules.lazy.compactMap(\.sparedWebsites).first ?? [])
        let removing = dnrRemoveParamRules.filter { $0.sparedWebsites == nil }

        var bundle = self
        bundle.dnrRemoveParamRules = removing.isEmpty ? [] : DNRRule.sparing(spared.subtracting(old).union(new)) + removing
        return bundle.stamped(now)
    }

    /// The bundle with the procedural rules of `delta` as well, such as one just picked on a page.
    public func mergingProcedural(
        from delta: WebExtensionRuleBundle,
        now: Date = .now
    ) -> WebExtensionRuleBundle {
        var bundle = self
        func add(_ rules: [CompiledProceduralRule], to existing: inout [CompiledProceduralRule]) {
            var seen = Set(existing)
            let new = rules.filter { seen.insert($0).inserted }
            existing += new
            bundle.activeProceduralCount += new.count
        }
        for (domain, rules) in delta.proceduralByDomain {
            var merged = proceduralByDomain[domain] ?? []
            add(rules, to: &merged)
            bundle.proceduralByDomain[domain] = merged
        }
        var merged = globalProcedural
        add(delta.globalProcedural, to: &merged)
        bundle.globalProcedural = merged
        return bundle.stamped(now)
    }

    /// The bundle with this date and the hash of its rules.
    func stamped(_ date: Date) -> WebExtensionRuleBundle {
        struct Rules: Encodable {
            let scriptletsByDomain: [String: [CompiledScriptletInvocation]]
            let proceduralByDomain: [String: [CompiledProceduralRule]]
            let globalProcedural: [CompiledProceduralRule]
            let clicksByDomain: [String: [ClickRule]]?
            let skipRules: [SkipRule]?
            let dnrRemoveParamRules: [DNRRule]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let rules = Rules(
            scriptletsByDomain: scriptletsByDomain,
            proceduralByDomain: proceduralByDomain,
            globalProcedural: globalProcedural,
            clicksByDomain: clicksByDomain,
            skipRules: skipRules,
            dnrRemoveParamRules: dnrRemoveParamRules
        )
        var bundle = self
        bundle.generatedAt = date
        bundle.sha256 = ((try? encoder.encode(rules)) ?? Data()).sha256Hex
        return bundle
    }
}
