// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

extension WebExtensionCompiler {
    func compileRemoveParamDNRRules(
        parsedLists: [ParsedFilterList],
        badFilters: BadFilters,
        exemptSites: Set<String>,
        enableBaselineTrackingCleanup: Bool
    ) -> [DNRRule] {
        // Collect `@@...$removeparam=<name>` exceptions so exempted params/domains are respected.
        // The key "*" stands for every parameter.
        var globalExemptParams: Set<String> = []
        var patternExemptParams: [String: Set<String>] = [:] // urlFilter -> exempted param names
        var domainExemptParams: [String: Set<String>] = [:]  // param -> exempted request/initiator domains

        func applies(_ rule: NetworkRule) -> Bool {
            !rule.advancedModifiers.isEmpty && !rule.isBadFilter && !rule.isRegex && !rule.hasUnsafeDomainWidening
                && !badFilters.cancels(rule)
        }
        func filter(of rule: NetworkRule) -> String { rule.pattern.isEmpty ? "*" : rule.pattern }

        for rule in parsedLists.lazy.flatMap(\.networkRules) where rule.isException && applies(rule) {
            for mod in rule.advancedModifiers {
                guard mod.lowercased() == "removeparam" || removedParam(in: mod) != nil else { continue }
                let param = removedParam(in: mod) ?? "*"
                let isForEveryParam = param == "*"
                if !rule.includeDomains.isEmpty && !isForEveryParam {
                    domainExemptParams[param, default: []].formUnion(rule.includeDomains)
                    continue
                }
                if rule.includeDomains.isEmpty {
                    if filter(of: rule) == "*" && !isForEveryParam { globalExemptParams.insert(param) }
                    patternExemptParams[filter(of: rule), default: []].insert(param)
                }
                if let domain = WebKitRegexTranslator.extractPureDomain(from: rule.pattern) {
                    domainExemptParams[param, default: []].insert(domain)
                }
            }
        }

        var rules: [DNRRule] = []
        if enableBaselineTrackingCleanup {
            let baselineParams = Self.baselineTrackingParams.filter { !globalExemptParams.contains($0) }
            rules = baselineParams.enumerated().map { index, param in
                DNRRule(
                    id: index + 1,
                    priority: Self.removeParamDNRPriority,
                    action: .removingParams([param]),
                    condition: .init(
                        urlFilter: "^\(param)=",
                        // Pages only, like list rules for every address below.
                        resourceTypes: ["main_frame"]
                    )
                )
            }
        }

        // Merge static `$removeparam=<name>` rules that have the same condition
        struct RemoveParamBucketKey: Hashable, Comparable {
            let urlFilter: String
            let initiatorDomains: [String]
            let excludedInitiatorDomains: [String]
            let excludedRequestDomains: [String]
            let domainType: String?
            let resourceTypes: [String]

            static func < (lhs: RemoveParamBucketKey, rhs: RemoveParamBucketKey) -> Bool {
                if lhs.urlFilter != rhs.urlFilter { return lhs.urlFilter < rhs.urlFilter }
                if lhs.initiatorDomains != rhs.initiatorDomains {
                    return lhs.initiatorDomains.lexicographicallyPrecedes(rhs.initiatorDomains)
                }
                if lhs.excludedInitiatorDomains != rhs.excludedInitiatorDomains {
                    return lhs.excludedInitiatorDomains.lexicographicallyPrecedes(rhs.excludedInitiatorDomains)
                }
                if lhs.excludedRequestDomains != rhs.excludedRequestDomains {
                    return lhs.excludedRequestDomains.lexicographicallyPrecedes(rhs.excludedRequestDomains)
                }
                let ldt = lhs.domainType ?? ""
                let rdt = rhs.domainType ?? ""
                if ldt != rdt { return ldt < rdt }
                return lhs.resourceTypes.lexicographicallyPrecedes(rhs.resourceTypes)
            }
        }
        var groupedParams: [RemoveParamBucketKey: Set<String>] = [:]

        for rule in parsedLists.lazy.flatMap(\.networkRules) where !rule.isException && applies(rule) {
            // Skip rules carrying other unsupported advanced modifiers besides `removeparam=`
            guard !rule.hasConflictingLoadType,
                  let hosts = Self.requestHosts(of: rule)
            else { continue }

            let filter = filter(of: rule)
            // WebKit does not block a frame that a redirect rule matched first, so with a rule for every
            // address an advert's frame would get through as soon as its address holds `gclid=`.
            let isForEveryAddress = filter == "*" && hosts.include.isEmpty && hosts.includeEntities.isEmpty && rule.includeDomains.isEmpty && !rule.hasUnsupportedIncludeDomains
            var dnrTypes = resolveDNRResourceTypes(for: rule)
            if isForEveryAddress { dnrTypes.removeAll { $0 == "sub_frame" } }
            // `$to=site.com` is the pattern `||site.com^`. Together with another pattern, `declarativeNetRequest` cannot express it.
            let names = hosts.include + hosts.includeEntities.map { $0.name + ".*" }
            guard names.isEmpty || filter == "*" else { continue }
            let filters = names.isEmpty ? [filter] : names.map { "||\($0)^" }
            guard !dnrTypes.isEmpty, filters.allSatisfy(isValidDNRURLFilter) else { continue }

            let domainType: String? = switch rule.loadType {
            case .firstParty: "firstParty"
            case .thirdParty: "thirdParty"
            case nil: nil
            }

            for param in rule.advancedModifiers.compactMap(removedParam) {
                // Skip if cancelled globally or on the exact same urlFilter
                if globalExemptParams.contains(param) { continue }
                if let exempt = patternExemptParams[filter], exempt.contains("*") || exempt.contains(param) { continue }
                if isForEveryAddress && enableBaselineTrackingCleanup && Self.baselineTrackingParams.contains(param) { continue }

                let excludedRequests = domainExemptParams[param] ?? []
                for urlFilter in filters.flatMap({ Self.urlFilters(matching: $0, withParam: param) }) {
                    let key = RemoveParamBucketKey(
                        urlFilter: urlFilter,
                        initiatorDomains: rule.includeDomains.sorted(),
                        excludedInitiatorDomains: excludedRequests.union(rule.excludeDomains).sorted(),
                        excludedRequestDomains: excludedRequests.union(hosts.exclude).sorted(),
                        domainType: domainType,
                        resourceTypes: dnrTypes
                    )
                    groupedParams[key, default: []].insert(param)
                }
            }
        }

        var websites = 0
        let groups = groupedParams.sorted { $0.key < $1.key }.prefix(max(0, Self.maxDNRRules - rules.count)).filter { group in
            let more = group.key.initiatorDomains.count + group.key.excludedInitiatorDomains.count + group.key.excludedRequestDomains.count
            guard websites + more <= Self.maxDNRWebsites else { return false }
            websites += more
            return true
        }
        rules += groups.enumerated().map { index, group in
            func orNil(_ domains: [String]) -> [String]? { domains.isEmpty ? nil : domains }
            return DNRRule(
                id: Self.firstListDNRRuleID + index,
                priority: Self.removeParamDNRPriority,
                action: .removingParams(group.value.sorted()),
                condition: .init(
                    urlFilter: group.key.urlFilter,
                    excludedRequestDomains: orNil(group.key.excludedRequestDomains),
                    initiatorDomains: orNil(group.key.initiatorDomains),
                    excludedInitiatorDomains: orNil(group.key.excludedInitiatorDomains),
                    domainType: group.key.domainType,
                    resourceTypes: group.key.resourceTypes
                )
            )
        }
        return rules.isEmpty ? [] : DNRRule.sparing(exemptSites.union(domainExemptParams["*"] ?? [])) + rules
    }

    /// The hosts in `$to=` and `$denyallow=`, or nil if the rule has more options than these and `$removeparam=`.
    private static func requestHosts(of rule: NetworkRule) -> RequestHosts? {
        let others = rule.advancedModifiers.filter { !$0.lowercased().hasPrefix("removeparam=") }
        return others.isEmpty ? RequestHosts() : RequestHosts(modifiers: others)
    }

    /// Narrows a `$removeparam` pattern to the URLs that carry the parameter.
    ///
    /// WebKit does not block a page or frame that a redirect rule matched first, even when the redirect
    /// changes nothing. A rule for every URL would therefore let frames through that the content blockers block.
    static func urlFilters(matching pattern: String, withParam param: String) -> [String] {
        // `^` matches the `?` or `&` before the name.
        let suffix = "^\(param)="
        if pattern.allSatisfy({ $0 == "*" }) { return [suffix] }
        // A pattern that is anchored at its end or already describes the query cannot take a suffix.
        if pattern.hasSuffix("|") || pattern.contains(where: { "?&=".contains($0) }) { return [pattern] }
        if pattern.hasSuffix("*") { return [pattern + suffix] }
        // In `||host/path^` the last `^` can be the `?` itself; after a bare host it is always the `/`.
        if pattern.hasSuffix("^"), WebKitRegexTranslator.extractPureDomain(from: pattern) == nil {
            return [pattern + String(suffix.dropFirst()), pattern + "*" + suffix]
        }
        return [pattern + "*" + suffix]
    }

    /// The name in `removeparam=name`, or `nil` for anything Aspis cannot remove, such as a regular expression.
    private func removedParam(in modifier: String) -> String? {
        guard modifier.lowercased().hasPrefix("removeparam=") else { return nil }
        let param = modifier.dropFirst("removeparam=".count).trimmingCharacters(in: .whitespaces)
        return isValidStaticQueryParam(param) ? param : nil
    }

    private func isValidStaticQueryParam(_ param: String) -> Bool {
        guard !param.isEmpty,
              !param.hasPrefix("/"),
              !param.hasPrefix("~"),
              param.utf8.count <= 128
        else {
            return false
        }
        return param.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == ".") }
    }

    private func isValidDNRURLFilter(_ filter: String) -> Bool {
        guard !filter.isEmpty, filter.utf8.count <= 2_048 else { return false }
        return WebKitRegexTranslator.isPrintableASCII(filter)
    }

    /// Maps uBO `NetworkRule` resource-type constraints to MV3 `declarativeNetRequest` resource types.
    private func resolveDNRResourceTypes(for rule: NetworkRule) -> [String] {
        let allDNRTypes: Set<String> = [
            "main_frame", "sub_frame", "script", "image", "stylesheet",
            "font", "xmlhttprequest", "media", "ping", "websocket", "other"
        ]

        func mapToDNR(_ type: ResourceType) -> [String] {
            switch type {
            case .document: ["main_frame", "sub_frame"]
            case .script: ["script"]
            case .image, .svgDocument: ["image"]
            case .styleSheet: ["stylesheet"]
            case .font: ["font"]
            case .fetch, .raw: ["xmlhttprequest"]
            case .media: ["media"]
            case .ping: ["ping"]
            case .websocket: ["websocket"]
            case .popup: ["main_frame"]
            case .other: ["other"]
            }
        }

        var included: Set<String> = []
        if rule.isDocumentRule { included.insert("main_frame") }
        if rule.isSubdocumentRule { included.insert("sub_frame") }
        for t in rule.resourceTypes {
            included.formUnion(mapToDNR(t))
        }

        var excluded: Set<String> = []
        if rule.isExcludedDocumentRule { excluded.insert("main_frame") }
        if rule.isExcludedSubdocumentRule { excluded.insert("sub_frame") }
        for t in rule.excludedResourceTypes {
            excluded.formUnion(mapToDNR(t))
        }

        if !included.isEmpty { return included.subtracting(excluded).sorted() }
        if !excluded.isEmpty { return allDNRTypes.subtracting(excluded).sorted() }
        // Default for `$removeparam` with no explicit resource type: navigation frames (`main_frame`, `sub_frame`)
        return ["main_frame", "sub_frame"]
    }
}
