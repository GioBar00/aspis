// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// The rules that `$badfilter` rules cancel, in whichever list they are.
struct BadFilters {
    private var keys: Set<String> = []
    private var patterns: Set<String> = []
    /// Domains whose whole block is cancelled, which also takes them out of hosts lists.
    private(set) var domains: Set<String> = []

    init(_ lists: [ParsedFilterList]) {
        for rule in lists.lazy.flatMap(\.networkRules) where rule.isBadFilter {
            keys.insert(rule.badFilterMatchKey)
            patterns.insert(rule.pattern.lowercased())
            if !rule.isException, !rule.isDocumentRule, let domain = rule.unconditionalDomain {
                domains.insert(domain)
            }
        }
    }

    func cancels(_ rule: NetworkRule) -> Bool {
        // The key takes long to build, and few rules share their pattern with a `$badfilter` rule.
        patterns.contains(rule.pattern.lowercased()) && keys.contains(rule.badFilterMatchKey)
    }
}

/// The sites on which `@@…$generichide`, `$specifichide` and `$elemhide` rules turn hiding rules off.
struct CosmeticFilteringExceptions {
    /// Sites without the rules for every site (`##.ad`).
    private(set) var genericHosts: Set<String> = []
    /// Sites without the rules for named sites (`example.com##.ad`).
    private(set) var specificHosts: Set<String> = []
    /// Rules whose pattern cannot be told apart by site.
    private(set) var unsupportedCount = 0

    init(_ lists: [ParsedFilterList], badFilters: BadFilters) {
        for rule in lists.lazy.flatMap(\.networkRules) {
            guard let hide = rule.cosmeticFilteringException, !badFilters.cancels(rule) else { continue }
            let hosts = (rule.cosmeticFilteringHosts ?? [])
                .compactMap { DomainNormalizer.normalizeDomain($0, allowIPv4: true) }
            if hosts.isEmpty { unsupportedCount += 1 }
            if hide.generic { genericHosts.formUnion(hosts) }
            if hide.specific { specificHosts.formUnion(hosts) }
        }
    }
}
