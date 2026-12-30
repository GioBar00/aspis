// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Takes tracking codes out of a link before someone passes it on, with the rules that Safari uses for the pages it opens, and
/// the codes in `shareCodes`.
/// It works whether or not Safari does the same, and also on websites where Aspis is paused: here someone asks for it.
public struct LinkCleaner: Sendable {
    private let rules: [DNRRule]
    /// The best known codes, if `rules` has nothing about them because Safari does not remove codes.
    private let known: Set<String>
    /// Where the rules do nothing.
    private let spared: [String]

    /// - Parameters:
    ///   - bundle: Without one, only the best known codes are removed.
    ///   - paused: The websites that `bundle` leaves alone because of the user's choice.
    init(bundle: WebExtensionRuleBundle?, paused: [String] = []) {
        let all = bundle.map { paused.isEmpty ? $0 : $0.patchingAllowlist(oldAllowlist: paused, newAllowlist: []) }?.dnrRemoveParamRules ?? []
        rules = all.filter { $0.sparedWebsites == nil }
        spared = all.lazy.compactMap(\.sparedWebsites).first ?? []
        known = rules.contains { $0.id < WebExtensionCompiler.firstListDNRRuleID } ? [] : Set(WebExtensionCompiler.baselineTrackingParams)
    }

    /// With the rules on this device.
    public init(store: any AspisStoring) async {
        let settings = await store.loadConfiguration()
        self.init(bundle: await store.loadWebExtensionBundle(), paused: settings.exemptions.websites(without: .links))
    }

    /// The link itself if there is nothing to remove.
    public func clean(_ link: URL) -> URL {
        guard ["http", "https"].contains(link.scheme?.lowercased()), let host = link.host()?.lowercased(),
              var parts = URLComponents(url: link, resolvingAgainstBaseURL: false), let items = parts.percentEncodedQueryItems
        else { return link }

        let names = Set(items.map { $0.name.removingPercentEncoding ?? $0.name })
        let isSpared = spared.contains { DomainNormalizer.domain(host, matchesScope: $0) }
        var codes = known.union(Self.shareCodes(on: host)).intersection(names)
        for rule in rules where !isSpared {
            // Only a few rules are about a code in this link, so the slow look at the address comes last.
            let found = names.intersection(rule.action.redirect?.transform.queryTransform.removeParams ?? []).subtracting(codes)
            if !found.isEmpty, applies(rule.condition, to: link.absoluteString, on: host) { codes.formUnion(found) }
        }
        guard !codes.isEmpty else { return link }
        let kept = items.filter { !codes.contains($0.name.removingPercentEncoding ?? $0.name) }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return parts.url ?? link
    }

    private func applies(_ condition: DNRRule.Condition, to address: String, on host: String) -> Bool {
        func isOn(_ websites: [String]?) -> Bool? { websites?.contains { DomainNormalizer.domain(host, matchesScope: $0) } }
        // A rule for links that begin on certain websites is about the website itself here, because nobody knows where the link will be opened.
        guard condition.resourceTypes.contains("main_frame"), isOn(condition.requestDomains) != false, isOn(condition.initiatorDomains) != false,
              isOn(condition.excludedRequestDomains) != true, isOn(condition.excludedInitiatorDomains) != true
        else { return false }
        guard let filter = condition.urlFilter,
              case .regexes(let expressions) = WebKitRegexTranslator.translate(pattern: filter, isRegex: false)
        else { return condition.urlFilter == nil }
        return expressions.contains { address.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }
}
