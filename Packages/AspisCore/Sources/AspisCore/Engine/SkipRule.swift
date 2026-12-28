// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A rule with `$urlskip`: the address of a tracking page has the page it leads to in it, so that one can be opened at once.
/// `background/skips.js` in the extension follows it. A changed name here has to change there, too.
public struct SkipRule: Codable, Equatable, Sendable, Hashable {
    /// The addresses it is about, as a regular expression for JavaScript with its flags after the last slash.
    public let address: String
    /// The websites of these addresses, if the rule names them apart (`$to=`).
    public let websites: [String]?
    /// How to find the address inside, one step after the other, as uBlock Origin writes them. Empty for an exception.
    public let steps: [String]
}

extension SkipRule {
    /// Nil for any other rule, and for what the extension could not do as the rule asks.
    init?(_ rule: NetworkRule) {
        guard !rule.isBadFilter, rule.includeKeys.isEmpty, rule.excludeKeys.isEmpty, !rule.hasUnsupportedIncludeDomains,
              rule.resourceTypes.isEmpty, rule.excludedResourceTypes.isEmpty, !rule.isSubdocumentRule, !rule.isExcludedDocumentRule,
              let address = rule.expressionForJavaScript
        else { return nil }
        var steps: [String]?
        var websites: [String]?
        for modifier in rule.advancedModifiers {
            let parts = modifier.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            switch parts[0].lowercased() {
            case "urlskip":
                steps = parts.count == 2 ? parts[1].split(separator: " ").map(String.init) : []
            case "to" where parts.count == 2 && !parts[1].contains("~"):
                websites = parts[1].lowercased().split(separator: "|").map(String.init)
            default:
                return nil
            }
        }
        guard let steps, rule.isException || (!steps.isEmpty && steps.allSatisfy(Self.isKnown)) else { return nil }
        self.init(address: address, websites: websites, steps: rule.isException ? [] : steps)
    }

    private static func isKnown(_ step: String) -> Bool {
        switch step.first {
        case "?": step.count > 1
        case "&": Int(step.dropFirst()).map { $0 > 0 } ?? false
        case "/": step.count > 2 && step.hasSuffix("/")
        default: ["#", "+https", "-base64", "-safebase64", "-uricomponent", "-blocked"].contains(step)
        }
    }
}

extension NetworkRule {
    /// The addresses as a regular expression for JavaScript, such as `/ads/i`. `*` for all of them, nil if there is none.
    var expressionForJavaScript: String? {
        let flags = matchCase ? "" : "i"
        if isRegex { return pattern + flags }
        guard case .regexes(let expressions) = WebKitRegexTranslator.translate(pattern: pattern, isRegex: false), expressions.count == 1
        else { return nil }
        return expressions[0] == ".*" ? "*" : "/\(expressions[0])/\(flags)"
    }
}
