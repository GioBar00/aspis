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

/// Finds the lines of the user's own rules that have no effect, and says why.
public enum OwnRulesCheck {
    public enum Reason: Equatable, Sendable { case selector, option, website, scriptlet(String), scriptletArguments(String), kind }

    public struct Problem: Equatable, Sendable, Identifiable {
        /// Counted from 1.
        public let line: Int
        public let rule: String
        public let reason: Reason
        public var id: Int { line }
    }

    /// - Parameter limit: How many lines to look at. More are a list, and belong into one.
    public static func problems(in text: String, limit: Int = 500) -> [Problem] {
        lines(of: text).prefix(limit).enumerated().compactMap { index, line in
            let rule = line.trimmingCharacters(in: .whitespaces)
            guard !rule.isEmpty, !rule.hasPrefix("!"), !Task.isCancelled, let reason = reason(against: rule) else { return nil }
            return Problem(line: index + 1, rule: rule, reason: reason)
        }
    }

    /// Where a line is in the text, to select it. `nil` if the text has changed and has no such line any more.
    public static func range(of problem: Problem, in text: String) -> Range<String.Index>? {
        let lines = lines(of: text)
        guard lines.indices.contains(problem.line - 1) else { return nil }
        let line = lines[problem.line - 1]
        return line.trimmingCharacters(in: .whitespaces) == problem.rule ? line.startIndex..<line.endIndex : nil
    }

    static func works(_ rule: String) -> Bool { reason(against: rule) == nil }

    private static func lines(of text: String) -> [Substring] { text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) }

    private static func reason(against rule: String) -> Reason? {
        let parsed = FilterParser().parse(rule, listID: ParsedFilterList.ownRulesID, slot: .custom)
        if let scriptlet = parsed.unsupportedScriptlets.first {
            return AuditedScriptlet.resolve(scriptlet.name) == nil ? .scriptlet(scriptlet.name) : .scriptletArguments(scriptlet.name)
        }
        return switch SafariRuleCompiler().compile(parsedLists: [parsed]).report.skippedRuleCounts.keys.first {
        case nil: nil
        case .invalidSelector: .selector
        case .unsupportedModifier: .option
        case .unsupportedDomainConstraint, .mixedDomainConstraints, .nonASCIIDomainOrPattern: .website
        default: .kind
        }
    }
}

public extension ParsedFilterList {
    /// Rules of the user's own for scriptlets that Aspis does not have, or not with these arguments.
    var unsupportedScriptlets: [ScriptletRule] {
        scriptletRules.filter { !$0.isException && AuditedScriptlet.resolve($0, inTrustedList: true) == nil }
    }
}
