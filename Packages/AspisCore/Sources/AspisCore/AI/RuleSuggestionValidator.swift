// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Mandatory security & syntax validation gate for every rule produced by Layer 4 AI,
/// Element Picker, or Safari Web Extension messages.
///
/// Guarantees that neither `FoundationModels`, heuristic generators, nor extension callers
/// can emit invalid WebKit regexes, arbitrary JavaScript, unverified scriptlets, destructive
/// wildcards (`*`, `@@*`, `@@||com^`, `##*`, `##body`), bare HTML tags, or cross-domain rules.
public enum RuleSuggestionValidator {
    /// Bare HTML landmark/element tags that must NEVER be accepted as standalone declarative
    /// hiding selectors (e.g., `example.com##body` or `example.com##section`).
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

        let parsed = FilterParser().parse(trimmed, listID: "ai-validate", slot: .custom)

        // Ensure the single line produced exactly one concrete rule (no silent drops)
        let parsedTotal = parsed.scriptletRules.count
            + parsed.proceduralRules.count
            + parsed.cosmeticRules.count
            + parsed.networkRules.count
            + parsed.hostRules.count
        guard parsedTotal == 1 else {
            return invalid("Rule could not be parsed as a single valid uBO filter.")
        }

        // 1. Audited scriptlet check (only allow static AuditedScriptlet allowlist)
        if let scriptlet = parsed.scriptletRules.first {
            guard !cosmeticOnly, allowScriptlets else {
                return invalid("Scriptlet rules are not permitted in this context.")
            }
            guard !scriptlet.hasUnsafeDomainWidening else {
                return invalid("Scriptlet has unsupported wildcard/regex domain constraint.")
            }
            guard scriptlet.isException || AuditedScriptlet.resolve(scriptlet.name) != nil else {
                return invalid("Scriptlet '\(scriptlet.name)' is not in Aspis's audited library.")
            }
            // Reject privileged `trusted-*` scriptlets from untrusted AI/user-assistant suggestions
            if let resolved = AuditedScriptlet.resolve(scriptlet.name),
               resolved.isTrustedOnly || scriptlet.name.lowercased().hasPrefix("trusted-")
            {
                return invalid("Privileged trusted-* scriptlets cannot be generated automatically.")
            }
            guard !scriptlet.includeDomains.isEmpty else {
                return invalid("Scriptlets must target a specific domain.")
            }
            if let required = normalizedRequiredHost,
               !domainsStayWithinScope(scriptlet.includeDomains, hostname: required)
            {
                return invalid("Rule targets a domain outside '\(required)'.")
            }
            return suggestion(.webExtensionScriptlet)
        }

        // 2. Procedural cosmetic check
        if let proc = parsed.proceduralRules.first {
            guard !proc.hasUnsafeDomainWidening else {
                return invalid("Procedural rule uses unsupported wildcard/regex domain.")
            }
            if cosmeticOnly && proc.isException {
                return invalid("Cosmetic exceptions are not permitted for element blocking.")
            }
            if let required = normalizedRequiredHost {
                guard !proc.includeDomains.isEmpty,
                      domainsStayWithinScope(proc.includeDomains, hostname: required)
                else {
                    return invalid("Procedural rule must be scoped to '\(required)'.")
                }
            } else if proc.includeDomains.isEmpty {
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

        // 3. Declarative cosmetic rules & cosmetic exceptions (`domain##selector`, `domain#@#selector`)
        if let cos = parsed.cosmeticRules.first {
            guard !cos.hasUnsafeDomainWidening else {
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
            guard !cos.includeDomains.isEmpty else {
                return invalid("Cosmetic rules must be scoped to at least one domain.")
            }
            if let required = normalizedRequiredHost,
               !domainsStayWithinScope(cos.includeDomains, hostname: required)
            {
                return invalid("Cosmetic rule targets a domain outside '\(required)'.")
            }

            if cos.isException {
                return suggestion(.safariNative)
            }
            // Compile positive cosmetic rule to confirm Safari WebKit JSON generation succeeds
            return compilesForSafari(parsed)
                ? suggestion(.safariNative)
                : invalid("Cosmetic rule could not compile for Safari Content Blocker.")
        }

        // Reject non-cosmetic rules when `cosmeticOnly` is requested (e.g., Smart AI Scan / Element Picker)
        if cosmeticOnly {
            return invalid("Only domain-scoped cosmetic rules are permitted here.")
        }

        // 4. Network rule safety checks (ban `*`, `@@*`, `@@||com^`, TLD-only blocks, unscoped wildcards)
        if let net = parsed.networkRules.first {
            guard !net.hasUnsafeDomainWidening else {
                return invalid("Network rule uses unsupported wildcard/regex domain.")
            }
            guard !isDestructiveNetworkPattern(net) else {
                return invalid("Overly broad wildcard or TLD-only network rule is not permitted.")
            }
            if let required = normalizedRequiredHost {
                guard !net.includeDomains.isEmpty,
                      domainsStayWithinScope(net.includeDomains, hostname: required)
                else {
                    return invalid("Network rule must be scoped to '\(required)'.")
                }
            }
        }

        // 5. Layer 1 Safari Content Blocker verification
        if compilesForSafari(parsed) {
            return suggestion(.safariNative)
        }

        // 6. Pure DNS host check (if host rule parsed cleanly)
        if let host = parsed.hostRules.first {
            if let required = normalizedRequiredHost,
               !DomainNormalizer.domain(host.domain, matchesScope: required)
            {
                return invalid("Host rule targets a domain outside '\(required)'.")
            }
            return suggestion(.dnsDomain)
        }

        return invalid("Rule could not compile to Safari WebKit, Layer 2, or DNS.")
    }

    public static func validateBatch(
        _ rawPairs: [(rule: String, rationale: String)]
    ) -> (valid: [ValidatedRuleSuggestion], rejectedCount: Int) {
        let checked = rawPairs.map { validate(rawRule: $0.rule, rationale: $0.rationale) }
        var seen: Set<String> = []
        let valid = checked.filter { $0.isValid && seen.insert($0.rule).inserted }
        return (valid, checked.count { !$0.isValid })
    }

    private static func compilesForSafari(_ parsed: ParsedFilterList) -> Bool {
        (SafariRuleCompiler().compile(parsedLists: [parsed]).payloads[.custom]?.ruleCount ?? 0) > 0
    }

    // MARK: - Safety Predicates

    private static func isDestructiveSelector(_ selector: String) -> Bool {
        // Reject comma-separated lists containing any bare forbidden tag, too (e.g. `.ad, body`)
        selector.lowercased().split(separator: ",").contains {
            forbiddenBareTagSelectors.contains($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func isDestructiveNetworkPattern(_ rule: NetworkRule) -> Bool {
        let pat = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        // Reject match-all patterns (`*`, `.*`, `/.*$/`, `||*`, empty pattern with no domain)
        if pat.isEmpty || pat == "*" || pat == ".*" || pat == "/.*/" || pat == "||*" || pat == "||*^" {
            return true
        }
        // Reject domain-anchored TLD-only patterns like `@@||com^` or `||org^` (no dot in host!)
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
            // Allow exact hostname, subdomain of hostname, or registrable parent of hostname
            // (e.g., visiting `www.example.com` allows `www.example.com` or `example.com`, never `bank.com`)
            DomainNormalizer.domain(hostname, matchesScope: domain)
                || DomainNormalizer.domain(domain, matchesScope: hostname)
        }
    }
}
