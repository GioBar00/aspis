// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md
import Foundation

/// Makes a filter rule from what someone fills in, without knowing how rules are written.
public struct RuleForm: Equatable, Sendable {
    public enum Kind: CaseIterable, Sendable { case block, allow, hide }

    public var kind = Kind.block
    /// A server or an address on it, to block or allow.
    public var address = ""
    /// Where the rule applies. Only hiding needs it.
    public var website = ""
    /// The part to hide.
    public var selector = ""

    public init() {}

    /// Whether everything the rule needs is filled in.
    public var isComplete: Bool {
        func isFilled(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return kind == .hide ? isFilled(website) && isFilled(selector) : isFilled(address)
    }

    /// `nil` if the entries make no rule that works.
    public var rule: String? {
        let place = website.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = DomainNormalizer.website(from: place)
        guard isComplete, place.isEmpty || host != nil, let rule = text(on: host), OwnRulesCheck.works(rule) else { return nil }
        return rule
    }

    private func text(on website: String?) -> String? {
        switch kind {
        case .hide:
            let selector = selector.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let website, CSSSelectorValidator.isValidWebKitSelector(selector) else { return nil }
            return "\(website)##\(selector)"
        case .block, .allow:
            guard let target else { return nil }
            return (kind == .allow ? "@@" : "") + target + (website.map { "$domain=\($0)" } ?? "")
        }
    }

    private var target: String? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/^https?:\/\//.ignoresCase(), with: "")
        guard let server = DomainNormalizer.normalizeDomain(text, stripSchemeAndPath: true, allowIPv4: true) else { return nil }
        let path = text.drop { $0 != "/" }.prefix { !"?#".contains($0) }
        guard path.count > 1 else { return "||\(server)^" }
        return path.wholeMatch(of: /[A-Za-z0-9\/_.~%*+-]+/) == nil ? nil : "||\(server)\(path)"
    }
}

/// Finds the lines of the user's own rules that have no effect.
public enum OwnRulesCheck {
    public struct Problem: Equatable, Sendable, Identifiable {
        /// Counted from 1.
        public let line: Int
        public let rule: String
        public var id: Int { line }
    }

    /// - Parameter limit: How many lines to look at. More are a list, and belong into one.
    public static func problems(in text: String, limit: Int = 500) -> [Problem] {
        text.split(separator: "\n", omittingEmptySubsequences: false).prefix(limit).enumerated().compactMap { index, line in
            let rule = line.trimmingCharacters(in: .whitespaces)
            guard !rule.isEmpty, !rule.hasPrefix("!"), !Task.isCancelled, !works(rule) else { return nil }
            return Problem(line: index + 1, rule: rule)
        }
    }

    static func works(_ rule: String) -> Bool {
        SafariRuleCompiler().compile(parsedLists: [FilterParser().parse(rule, listID: "check", slot: .custom)]).report.skippedRuleCounts.isEmpty
    }
}
