// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Network rules that ask for more than Safari's content blockers can do, and that a script in the page does instead.
extension NetworkRule {
    /// The rule as scriptlet rules. Empty for every other one.
    var scriptletRules: [ScriptletRule] {
        advancedModifiers.isEmpty ? [] : RedirectRule.scriptletRules(for: self) + ContentPolicyRule.scriptletRules(for: self)
    }

    /// The sites a rule names. A rule without any, for a file or a page of the site itself, is about the host in its pattern.
    var sites: DomainConstraints? {
        if !includeKeys.isEmpty { return domains }
        guard !isException, !hasUnsupportedIncludeDomains, loadType != .thirdParty else { return nil }
        var sites = domains
        if let host = WebKitRegexTranslator.anchoredHost(of: pattern) {
            sites.include = [host.hasPrefix("www.") ? String(host.dropFirst(4)) : host]
        } else if let entity = entityInPattern {
            sites.entities.include = [entity]
        } else {
            return nil
        }
        return sites
    }

    /// Whether the pattern is about whole sites, not some of their addresses.
    var isAboutWholeSites: Bool {
        pattern.isEmpty || pattern == "*" || entityInPattern != nil || WebKitRegexTranslator.extractPureDomain(from: pattern) != nil
    }

    /// `||name.*^` for a site under every country's ending.
    private var entityInPattern: EntityDomain? {
        guard pattern.hasPrefix("||"), !isRegex else { return nil }
        return EntityDomain(token: String(pattern.dropFirst(2).drop { $0 == "^" }.prefix { $0 != "^" }))
    }

    /// The addresses as a regular expression for JavaScript, such as `/ads/i`. `*` for all of them, nil if there is none.
    var expressionForJavaScript: String? {
        let flags = matchCase ? "" : "i"
        if isRegex { return pattern + flags }
        guard case .regexes(let expressions) = WebKitRegexTranslator.translate(pattern: pattern, isRegex: false), expressions.count == 1
        else { return nil }
        return expressions[0] == ".*" ? "*" : "/\(expressions[0])/\(flags)"
    }
}
