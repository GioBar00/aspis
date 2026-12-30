// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Compares the site keys that rules are indexed by: domains, and entities such as `google.*`.
/// Remembers the answers, because every rule is compared with every exception.
private struct SiteKeyScopes {
    private var known: [String: (all: Set<String>, entities: Set<String>)] = [:]

    private mutating func scopes(of key: String) -> (all: Set<String>, entities: Set<String>) {
        if let found = known[key] { return found }
        let entities: Set<String>
        var all: Set<String>
        if key.hasPrefix("/") || key.hasSuffix(">>") {
            // Which names a pattern takes in, and what is inside a page, cannot be told from here.
            entities = []
            all = []
        } else if key.hasSuffix(".*") {
            let labels = key.split(separator: ".")
            entities = Set(labels.indices.dropLast().map { labels[$0...].joined(separator: ".") })
            all = entities
        } else {
            entities = Set(EntityDomain.keys(ofHost: key))
            all = entities.union(WebExtensionRuleBundle.domainSuffixes(of: key))
        }
        all.insert(key)
        known[key] = (all, entities)
        return (all, entities)
    }

    /// Whether every host of `key` is one of `scope`'s.
    mutating func isKey(_ key: String, within scope: String) -> Bool {
        scopes(of: key).all.contains(scope)
    }

    /// Whether `key` takes in some, but not all, hosts of `scope`: `m.example.com` or `m.example.*` of `example.com`.
    mutating func key(_ key: String, narrows scope: String) -> Bool {
        guard !isKey(scope, within: key) else { return false }
        if isKey(key, within: scope) { return true }
        return key.hasSuffix(".*") && !scopes(of: key).entities.isDisjoint(with: scopes(of: scope).entities)
    }
}

/// The rules of each site, each rule once.
private struct RulesBySite<Rule: Hashable> {
    private(set) var rules: [String: [Rule]] = [:]
    private var seen: [String: Set<Rule>] = [:]
    var count: Int { rules.values.reduce(0) { $0 + $1.count } }

    mutating func add(_ rule: Rule, for site: String) {
        if seen[site, default: []].insert(rule).inserted { rules[site, default: []].append(rule) }
    }
}

/// Turns what Safari's content blockers cannot do into the rules of Aspis: Extra: scriptlets, procedural hiding rules and `$removeparam`.
public struct WebExtensionCompiler: Sendable {
    /// Safari allows 30,000, but counts the old rules too while they are replaced, up to version 27.3.
    public static let maxDNRRules = 10_000

    /// How many websites all list rules may name together. Safari makes one more rule of its own for each, and its compiler needs gigabytes
    /// for some hundred thousand. All lists that Aspis offers together name about 2,000.
    static let maxDNRWebsites = 10_000

    /// The built-in tracking-parameter rules have the IDs from 1, one per parameter, and the list rules the
    /// IDs from here. The extension installs the built-in ones alone if Safari rejects the list rules.
    public static let firstListDNRRuleID = 10_000

    /// For the rules that leave websites alone, which stay when Safari rejects the list rules.
    static let firstSparingDNRRuleID = firstListDNRRuleID - 10

    /// Every `$removeparam` rule shares one priority. Safari then applies all the rules that match a URL;
    /// with different priorities it applied only the highest, so the list rules hid the built-in one.
    public static let removeParamDNRPriority = 1

    /// Lists permitted to invoke privileged `trusted-*` scriptlets, such as `trusted-replace-{fetch,xhr}-response`
    /// and `trusted-set-cookie`. A list that someone adds is not among them.
    public static let defaultTrustedListIDs: Set<String> = [
        "starter-extra",
        "ublock-filters",
        "ublock-privacy",
        "ublock-badware",
        "ublock-annoyances-cookies",
        "ublock-annoyances-others",
        "ublock-unbreak",
        "ublock-quick-fixes",
        ParsedFilterList.ownRulesID
    ]

    /// Built-in high-confidence tracking query parameters stripped when tracking cleanup is enabled.
    public static let baselineTrackingParams: [String] = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid", "yclid",
        "mc_cid", "mc_eid", "igshid", "_hsenc", "_hsmi", "mkt_tok", "ref_src"
    ]

    public init() {}

    public func compile(
        parsedLists: [ParsedFilterList],
        allowlistedDomains: [String] = [],
        enableBaselineTrackingCleanup: Bool = true,
        trustedListIDs: Set<String> = Self.defaultTrustedListIDs,
        now: Date = .now
    ) -> WebExtensionRuleBundle {
        // 0. What applies across all lists: `$badfilter`, and `@@||site^$document`.
        // Sites the lists exempt with `@@||site^$document` lose their scriptlets and procedural rules here.
        // Sites the user paused do not: the extension checks the pause list on every page, so resuming a
        // site needs no recompile. Only the DNR rules, which run outside the extension's scripts, exclude them.
        let badFilters = BadFilters(parsedLists)
        var exemptSites: Set<String> = []
        for rule in parsedLists.lazy.flatMap(\.networkRules) where rule.isPageException && !rule.isBadFilter {
            if !rule.isRegex, rule.loadType == nil, rule.domains == DomainConstraints(),
               rule.advancedModifiers.isEmpty, !badFilters.cancels(rule),
               let pureDomain = WebKitRegexTranslator.extractPureDomain(from: rule.pattern)
            {
                exemptSites.insert(pureDomain)
            }
        }

        // Rules are indexed by site key: a domain, or an entity such as `google.*`.
        var scopes = SiteKeyScopes()

        // 1. Collect scriptlet exceptions (`domain#@#+js(name, ...)`, global `#@#+js(...)`)
        struct ScriptletException: Hashable {
            /// Empty for every site.
            let domain: String
            /// `nil` for every scriptlet (`#@#+js()`).
            let scriptlet: AuditedScriptlet?
            /// Empty for every use of the scriptlet.
            let args: [String]
        }
        var scriptletExceptions: Set<ScriptletException> = []
        let scriptletRules = parsedLists.map { list in
            list.scriptletRules + list.networkRules.filter { !$0.advancedModifiers.isEmpty && !badFilters.cancels($0) }.flatMap(\.scriptletRules)
        }
        for rule in scriptletRules.lazy.joined() where rule.isException {
            if rule.widensInExtension { continue }
            // `~bad.com#@#+js(…)` leaves bad.com out of the exception. Not supported, so the scriptlet stays on.
            if rule.includeKeys.isEmpty && !rule.excludeKeys.isEmpty { continue }
            let scriptlet = AuditedScriptlet.resolve(rule.name)
            guard rule.name.isEmpty || scriptlet != nil else { continue }
            for domain in rule.includeKeys.isEmpty ? [""] : rule.includeKeys {
                scriptletExceptions.insert(
                    ScriptletException(domain: domain, scriptlet: scriptlet, args: rule.name.isEmpty ? [] : rule.arguments)
                )
            }
        }

        // 2. Compile audited scriptlets indexed by domain
        var scriptlets = RulesBySite<CompiledScriptletInvocation>()
        var clicks = RulesBySite<ClickRule>()
        var unsupportedScriptletCount = 0

        // `#@#+js()` switches every scriptlet off, and then none counts as unsupported.
        let allScriptletsAreOff = scriptletExceptions.contains(ScriptletException(domain: "", scriptlet: nil, args: []))
        for (list, rules) in allScriptletsAreOff ? [] : Array(zip(parsedLists, scriptletRules)) {
            let isTrustedList = trustedListIDs.contains(list.listID)
            for rule in rules where !rule.isException {
                // `trusted-…` scriptlets are only for the trusted lists.
                guard let resolved = AuditedScriptlet.resolve(rule, inTrustedList: isTrustedList) else {
                    unsupportedScriptletCount += 1
                    continue
                }
                if rule.widensInExtension { continue }

                // The sites without this rule: page-wide `@@||example.com^$document`, and matching `#@#+js()`.
                let exceptions = scriptletExceptions.filter {
                    ($0.scriptlet == nil || $0.scriptlet == resolved) && ($0.args.isEmpty || $0.args == rule.arguments)
                }
                if exceptions.contains(where: \.domain.isEmpty) { continue }
                let exceptedSites = exemptSites.union(exceptions.map(\.domain))

                let click = resolved.runsInPage ? nil : ClickRule(arguments: rule.arguments)

                // For safety and performance, scriptlets must be scoped to at least one site.
                for domain in rule.includeKeys {
                    // An exception for a site also holds below it
                    // (e.g., `example.com#@#+js()` suppresses `sub.example.com##+js(...)`)
                    if exceptedSites.contains(where: { scopes.isKey(domain, within: $0) }) { continue }
                    let excluded = Set(rule.excludeKeys).union(exceptedSites.filter { scopes.key($0, narrows: domain) })
                    let excludedDomains = excluded.isEmpty ? nil : excluded.sorted()
                    if var click {
                        click.excludedDomains = excludedDomains
                        clicks.add(click, for: domain)
                    } else {
                        scriptlets.add(
                            CompiledScriptletInvocation(name: resolved.name, args: rule.arguments, excludedDomains: excludedDomains),
                            for: domain
                        )
                    }
                }
            }
        }

        // 3. Collect procedural exceptions (separating global, positive, and negated `~domain#@#`)
        var proceduralExceptionsBySelector: [String: Set<String>] = [:]
        var negatedProceduralExceptionsBySelector: [String: Set<String>] = [:]
        var globalProceduralExceptions: Set<String> = []
        for rule in parsedLists.lazy.flatMap(\.proceduralRules) where rule.isException {
            if rule.widensInExtension { continue }
            if !rule.includeKeys.isEmpty {
                proceduralExceptionsBySelector[rule.selector, default: []].formUnion(rule.includeKeys)
            } else if rule.excludeKeys.isEmpty {
                globalProceduralExceptions.insert(rule.selector)
            } else {
                negatedProceduralExceptionsBySelector[rule.selector, default: []].formUnion(rule.excludeKeys)
            }
        }

        // `@@||host^$generichide` turns off the generic procedural rules on `host`, `$specifichide` the
        // site-specific ones, and `$elemhide` both. Other patterns cannot be told apart by host here.
        let hideExceptions = CosmeticFilteringExceptions(parsedLists, badFilters: badFilters)

        var procedural = RulesBySite<CompiledProceduralRule>()
        var globalProcedural: [CompiledProceduralRule] = []
        var seenGlobalProc: Set<CompiledProceduralRule> = []

        for rule in parsedLists.lazy.flatMap(\.proceduralRules) where !rule.isException {
            if rule.widensInExtension { continue }
            if globalProceduralExceptions.contains(rule.selector) { continue }
            guard let chains = ProceduralSelectorParser.chains(of: rule.selector) else { continue }
            func compiled(excluding domains: Set<String>) -> [CompiledProceduralRule] {
                chains.map { chain in
                    CompiledProceduralRule(
                        raw: "##\(rule.selector)",
                        baseSelector: chain.baseSelector,
                        steps: chain.steps,
                        excludedDomains: domains.isEmpty ? nil : domains.sorted()
                    )
                }
            }

            var includes = rule.includeKeys
            if let keepOnly = negatedProceduralExceptionsBySelector[rule.selector] {
                if includes.isEmpty {
                    includes = keepOnly.sorted()
                } else {
                    includes = includes.filter { include in keepOnly.contains { scopes.isKey(include, within: $0) } }
                    if includes.isEmpty { continue }
                }
            }

            let excluded = Set(rule.excludeKeys)
                .union(proceduralExceptionsBySelector[rule.selector] ?? [])
                .union(exemptSites)

            if includes.isEmpty {
                // Only allow global procedural rules with a concrete, non-wildcard base selector
                guard chains.allSatisfy({ !$0.baseSelector.isEmpty && $0.baseSelector != "*" }) else { continue }
                for compiled in compiled(excluding: excluded.union(hideExceptions.genericHosts)) where seenGlobalProc.insert(compiled).inserted {
                    globalProcedural.append(compiled)
                }
                continue
            }
            let excludedSpecific = excluded.union(hideExceptions.specificHosts)
            for domain in includes {
                // Exact or parent-domain `#@#` exception suppresses this domain
                if excludedSpecific.contains(where: { scopes.isKey(domain, within: $0) }) { continue }
                // Retain only subdomain exclusions relevant to `domain`
                for rule in compiled(excluding: excludedSpecific.filter { scopes.key($0, narrows: domain) }) { procedural.add(rule, for: domain) }
            }
        }

        // 4. Compile `$removeparam` tracking cleanup rules to MV3 declarativeNetRequest
        let normalizedAllowlist = allowlistedDomains.compactMap {
            DomainNormalizer.normalizeDomain($0, stripSchemeAndPath: true, allowIPv4: true)
        }
        let dnrRules = compileRemoveParamDNRRules(
            parsedLists: parsedLists,
            badFilters: badFilters,
            exemptSites: exemptSites.union(normalizedAllowlist),
            enableBaselineTrackingCleanup: enableBaselineTrackingCleanup
        )

        // 5. Tracking pages to skip (`$urlskip`), which only a trusted list may name: another one could send people anywhere
        let skipRules = parsedLists.lazy.filter { trustedListIDs.contains($0.listID) }.flatMap(\.networkRules)
            .filter { !$0.advancedModifiers.isEmpty && !badFilters.cancels($0) }.compactMap(SkipRule.init)

        return WebExtensionRuleBundle(
            scriptletsByDomain: scriptlets.rules,
            proceduralByDomain: procedural.rules,
            globalProcedural: globalProcedural,
            clicksByDomain: clicks.rules,
            skipRules: Set(skipRules).sorted { ($0.address, $0.steps.joined()) < ($1.address, $1.steps.joined()) },
            dnrRemoveParamRules: dnrRules,
            activeScriptletCount: scriptlets.count + clicks.count,
            unsupportedScriptletCount: unsupportedScriptletCount,
            activeProceduralCount: procedural.count + globalProcedural.count,
            dnrRuleCount: dnrRules.count { $0.sparedWebsites == nil }
        ).stamped(now)
    }
}
