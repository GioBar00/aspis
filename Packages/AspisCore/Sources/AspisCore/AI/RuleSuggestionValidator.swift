// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Foundation

/// Every rule that a person did not write passes through here: from the rule helper, from the picker, and from a message of
/// Aspis: Extra. It lets nothing through that would block or hide too much (`*`, `@@||com^`, `##body`), belongs to another website,
/// or needs a scriptlet that Aspis does not have.
public enum RuleSuggestionValidator {
    /// Alone, one of these would hide most of a page.
    private static let forbiddenBareTagSelectors: Set<String> = [
        "*", "html", "head", "body", "main", "div", "section", "article",
        "header", "footer", "nav", "aside", "form", "span", "p", "a",
        "ul", "ol", "li", "table", "img", "iframe", "script", "style"
    ]

    public static func validate(
        rawRule: String,
        rationale: String,
        requiredHostname: String? = nil,
        cosmeticOnly: Bool = false,
        allowScriptlets: Bool = true
    ) -> ValidatedRuleSuggestion {
        let trimmed = rawRule
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        func suggestion(_ layer: RuleTargetLayer) -> ValidatedRuleSuggestion {
            ValidatedRuleSuggestion(rule: trimmed, layer: layer, rationale: rationale)
        }
        func invalid(_ reason: String) -> ValidatedRuleSuggestion { suggestion(.invalid(reason)) }

        guard !trimmed.isEmpty,
              trimmed.count <= 1_024,
              !trimmed.contains("\n"),
              !trimmed.contains("\r"),
              !trimmed.hasPrefix("!"),
              !trimmed.lowercased().contains("javascript:"),
              !trimmed.lowercased().contains("<script")
        else {
            return invalid("Empty, multiline, comment, or unsafe content.")
        }

        let normalizedRequiredHost: String?
        if let rawHost = requiredHostname, !rawHost.isEmpty {
            guard let cleanHost = DomainNormalizer.normalizeDomain(rawHost, stripSchemeAndPath: true, allowIPv4: true) else {
                return invalid("Invalid target hostname constraint.")
            }
            normalizedRequiredHost = cleanHost
        } else {
            normalizedRequiredHost = nil
        }

        let parsed = FilterParser().parse(trimmed, listID: "ai-validate", slot: .ads)

        // The parser leaves out what it does not understand, without saying so.
        let parsedTotal = parsed.scriptletRules.count
            + parsed.proceduralRules.count
            + parsed.cosmeticRules.count
            + parsed.networkRules.count
            + parsed.hosts.count
        guard parsedTotal == 1 else {
            return invalid("Rule could not be parsed as a single valid uBO filter.")
        }

        if let scriptlet = parsed.scriptletRules.first {
            guard !cosmeticOnly, allowScriptlets else {
                return invalid("Scriptlet rules are not permitted in this context.")
            }
            guard !scriptlet.sites.widensWithoutOthers else {
                return invalid("Scriptlet has unsupported wildcard/regex domain constraint.")
            }
            guard scriptlet.isException || AuditedScriptlet.resolve(scriptlet.name) != nil else {
                return invalid("Scriptlet '\(scriptlet.name)' is not in Aspis's audited library.")
            }
            if let resolved = AuditedScriptlet.resolve(scriptlet.name),
               resolved.isTrustedOnly || scriptlet.name.lowercased().hasPrefix("trusted-")
            {
                return invalid("Privileged trusted-* scriptlets cannot be generated automatically.")
            }
            guard !scriptlet.sites.includedDomains.isEmpty else {
                return invalid("Scriptlets must target a specific domain.")
            }
            if let required = normalizedRequiredHost,
               !domainsStayWithinScope(scriptlet.sites.includedDomains, hostname: required)
            {
                return invalid("Rule targets a domain outside '\(required)'.")
            }
            return suggestion(.webExtensionScriptlet)
        }

        if let proc = parsed.proceduralRules.first {
            guard !proc.sites.widensWithoutOthers else {
                return invalid("Procedural rule uses unsupported wildcard/regex domain.")
            }
            if cosmeticOnly && proc.isException {
                return invalid("Cosmetic exceptions are not permitted for element blocking.")
            }
            if let required = normalizedRequiredHost {
                guard !proc.sites.includedDomains.isEmpty,
                      domainsStayWithinScope(proc.sites.includedDomains, hostname: required)
                else {
                    return invalid("Procedural rule must be scoped to '\(required)'.")
                }
            } else if proc.sites.includedDomains.isEmpty {
                return invalid("Global unscoped procedural rules are not permitted.")
            }

            let webExt = WebExtensionCompiler().compile(
                parsedLists: [parsed],
                enableBaselineTrackingCleanup: false
            )
            return webExt.activeProceduralCount > 0
                ? suggestion(.webExtensionProcedural)
                : invalid("Procedural selector uses an unsupported or unsafe operator chain.")
        }

        if let cos = parsed.cosmeticRules.first {
            guard !cos.sites.widensWithoutOthers else {
                return invalid("Cosmetic rule uses unsupported wildcard/regex domain.")
            }
            if cosmeticOnly && cos.isException {
                return invalid("Cosmetic exceptions are not permitted for element blocking.")
            }
            let selector = cos.selector.trimmingCharacters(in: .whitespacesAndNewlines)
            guard CSSSelectorValidator.isValidWebKitSelector(selector) else {
                return invalid("Invalid CSS selector for Safari Content Blocker.")
            }
            guard !isDestructiveSelector(selector) else {
                return invalid("Overly broad bare-tag or universal selector '\(selector)' is not permitted.")
            }
            guard !cos.sites.includedDomains.isEmpty else {
                return invalid("Cosmetic rules must be scoped to at least one domain.")
            }
            if let required = normalizedRequiredHost,
               !domainsStayWithinScope(cos.sites.includedDomains, hostname: required)
            {
                return invalid("Cosmetic rule targets a domain outside '\(required)'.")
            }

            if cos.isException {
                return suggestion(.safariNative)
            }
            return compilesForSafari(parsed)
                ? suggestion(.safariNative)
                : invalid("Cosmetic rule could not compile for Safari Content Blocker.")
        }

        if cosmeticOnly {
            return invalid("Only domain-scoped cosmetic rules are permitted here.")
        }

        if let net = parsed.networkRules.first {
            guard !net.sites.widensWithoutOthers else {
                return invalid("Network rule uses unsupported wildcard/regex domain.")
            }
            guard !isDestructiveNetworkPattern(net) else {
                return invalid("Overly broad wildcard or TLD-only network rule is not permitted.")
            }
            if let required = normalizedRequiredHost {
                guard !net.sites.includedDomains.isEmpty,
                      domainsStayWithinScope(net.sites.includedDomains, hostname: required)
                else {
                    return invalid("Network rule must be scoped to '\(required)'.")
                }
            }
        }

        if compilesForSafari(parsed) {
            return suggestion(.safariNative)
        }

        if let host = parsed.hosts.first {
            if let required = normalizedRequiredHost,
               !DomainNormalizer.domain(host, matchesScope: required)
            {
                return invalid("Host rule targets a domain outside '\(required)'.")
            }
            return suggestion(.dnsDomain)
        }

        return invalid("Rule works neither in Safari nor in Aspis: Extra nor in the DNS Shield.")
    }

    public static func validateBatch(
        _ rawPairs: [(rule: String, rationale: String)]
    ) -> (valid: [ValidatedRuleSuggestion], rejectedCount: Int) {
        let checked = rawPairs.map { validate(rawRule: $0.rule, rationale: $0.rationale) }
        var seen: Set<String> = []
        let valid = checked.filter { $0.isValid && seen.insert($0.rule).inserted }
        return (valid, checked.count { !$0.isValid })
    }

    /// Not as rules of the custom blocker: it leaves out an exception that nothing in it needs.
    private static func compilesForSafari(_ parsed: ParsedFilterList) -> Bool {
        (SafariRuleCompiler().compile(parsedLists: [parsed]).payloads[parsed.slot]?.ruleCount ?? 0) > 0
    }

    // MARK: - Safety Predicates

    private static func isDestructiveSelector(_ selector: String) -> Bool {
        // Also as one of several: `.ad, body`.
        selector.lowercased().split(separator: ",").contains {
            forbiddenBareTagSelectors.contains($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func isDestructiveNetworkPattern(_ rule: NetworkRule) -> Bool {
        let pat = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if pat.isEmpty || pat == "*" || pat == ".*" || pat == "/.*/" || pat == "||*" || pat == "||*^" {
            return true
        }
        // `||com^` is half the internet.
        if pat.hasPrefix("||") {
            var body = pat.dropFirst(2)
            if let cut = body.firstIndex(where: { $0 == "^" || $0 == "/" || $0 == "?" || $0 == "*" }) {
                body = body[..<cut]
            }
            if !body.contains(".") {
                return true
            }
        }
        return false
    }

    private static func domainsStayWithinScope(_ domains: [String], hostname: String) -> Bool {
        guard !domains.isEmpty else { return false }
        return domains.allSatisfy { domain in
            // On www.example.com, a rule may be for it, for example.com, or for a website below it.
            DomainNormalizer.domain(hostname, matchesScope: domain)
                || DomainNormalizer.domain(domain, matchesScope: hostname)
        }
    }
}
