// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A network rule with `$redirect` or `$redirect-rule`: the page gets a harmless file in place of the blocked one, so it does not notice.
///
/// Safari's content blockers can only block, so the scriptlet `stand-in` does it in the page, after another rule has blocked the file. Aspis
/// does not block for `$redirect` itself: without Aspis: Extra the page would get nothing in its place, and could break. A redirect of
/// Aspis: Extra itself would come too late, because Safari asks the content blockers first.
///
/// Only for rules that name their sites, or are about files of the site they name in the pattern.
enum RedirectRule {
    /// What is replaced, as `stand-in` names it.
    enum Kind: String {
        case script, image, media, request
    }

    /// The files in `Scriptlets/programs`.
    enum Program: String, CaseIterable {
        case adBlockDetector = "ad-block-detector"
        case adsAllowed = "ads-allowed"
        case amazonApstag = "amazon-apstag"
        case fingerprint2
        case googleAdSense = "google-adsense"
        case googleAnalytics = "google-analytics"
        case googleIMA = "google-ima"
        case googlePublisherTag = "google-publisher-tag"
    }

    /// The files of uBlock Origin that Aspis has something for, by all their names.
    private enum File {
        /// Nothing at all. It serves as a script and as an answer.
        case empty
        case program(Program)
        case image
        case silence
        /// An answer that is more than nothing, by its name in `stand-ins.js`.
        case text(String)

        init?(name: String) {
            switch name {
            case "noopjs", "noop.js", "empty", "nooptext", "noop.txt": self = .empty
            case "1x1.gif", "2x2.png", "3x2.png", "32x32.png": self = .image
            case "noopmp3-0.1s", "noop-0.1s.mp3", "noop-0.5s.mp3", "noopmp4-1s", "noop-1s.mp4": self = .silence
            case "noopjson", "noop.json": self = .text("json")
            case "noopvast-2.0", "noop-vast2.xml": self = .text("vast-2")
            case "noopvast-3.0", "noop-vast3.xml": self = .text("vast-3")
            case "noopvast-4.0", "noop-vast4.xml": self = .text("vast-4")
            case "noopvmap-1.0", "noop-vmap1.xml": self = .text("vmap")
            case "google-ima.js": self = .program(.googleIMA)
            case "googletagservices_gpt.js", "googletagservices.com/gpt.js", "googletagservices-gpt": self = .program(.googlePublisherTag)
            case "googlesyndication_adsbygoogle.js", "googlesyndication.com/adsbygoogle.js", "googlesyndication-adsbygoogle":
                self = .program(.googleAdSense)
            case "google-analytics_analytics.js", "google-analytics.com/analytics.js", "google-analytics",
                 "googletagmanager_gtm.js", "googletagmanager.com/gtm.js", "googletagmanager-gtm": self = .program(.googleAnalytics)
            case "amazon_apstag.js", "amazon-apstag": self = .program(.amazonApstag)
            case "fingerprint2.js": self = .program(.fingerprint2)
            case "nofab.js", "fuckadblock.js-3.2.0": self = .program(.adBlockDetector)
            case "prebid-ads.js": self = .program(.adsAllowed)
            default: return nil
            }
        }

        /// What it can stand in for. The first one counts for a rule that names no type.
        var kinds: [Kind] {
            switch self {
            case .empty: [.script, .request]
            case .program: [.script]
            case .image: [.image]
            case .silence: [.media]
            case .text: [.request]
            }
        }

        var content: String? {
            switch self {
            case .program(let program): program.rawValue
            case .text(let name): name
            case .empty, .image, .silence: nil
            }
        }
    }

    /// The rule as scriptlet rules, one for each kind of file. An exception switches off every stand-in on its sites. Empty for any other
    /// rule, and for what Aspis cannot do.
    static func scriptletRules(for rule: NetworkRule) -> [ScriptletRule] {
        guard !rule.advancedModifiers.isEmpty, !rule.isBadFilter, let redirect = redirect(of: rule), let sites = sites(of: rule) else { return [] }
        if rule.isException {
            return [ScriptletRule(raw: rule.raw, name: "stand-in", arguments: [], isException: true, domains: sites)]
        }
        guard rule.advancedModifiers.count == 1, !rule.hasConflictingLoadType, let file = File(name: redirect.file), let pattern = expression(for: rule)
        else { return [] }
        // The page's side does not know which sites belong together. That matters only where nothing else has blocked the file, and a host
        // in the pattern says enough.
        let isExact = rule.loadType == nil || rule.pattern.hasPrefix("||")
        return kinds(of: rule, for: file, named: redirect.file).map { kind in
            // Few lists block a video, so the page never asks for one that the rule itself is to block.
            let content = kind == .media && redirect.blocks && isExact ? "always" : file.content
            return ScriptletRule(raw: rule.raw, name: "stand-in", arguments: [kind.rawValue, pattern] + (content.map { [$0] } ?? []), isException: false, domains: sites)
        }
    }

    /// The sites a rule names. A rule without any, for a file of the site itself, is about the host in its pattern.
    private static func sites(of rule: NetworkRule) -> DomainConstraints? {
        if !rule.includeKeys.isEmpty { return rule.domains }
        guard !rule.isException, !rule.hasUnsupportedIncludeDomains, rule.loadType != .thirdParty,
              let host = WebKitRegexTranslator.anchoredHost(of: rule.pattern)
        else { return nil }
        var sites = rule.domains
        sites.include = [host.hasPrefix("www.") ? String(host.dropFirst(4)) : host]
        return sites
    }

    /// The name of the file, without the priority after it (`noopjs:10`), and whether the rule also blocks. The name is empty for an
    /// exception to all of them.
    private static func redirect(of rule: NetworkRule) -> (file: String, blocks: Bool)? {
        for modifier in rule.advancedModifiers {
            let parts = modifier.split(separator: "=", maxSplits: 1)
            guard let name = parts.first?.lowercased(), name == "redirect" || name == "redirect-rule" else { continue }
            if parts.count == 2 { return parts[1].split(separator: ":").first.map { (String($0), name == "redirect") } }
            return rule.isException ? ("", false) : nil
        }
        return nil
    }

    private static func kinds(of rule: NetworkRule, for file: File, named name: String) -> [Kind] {
        // Without a type, the file tells it.
        if rule.resourceTypes.isEmpty {
            guard rule.excludedResourceTypes.isEmpty, !rule.isSubdocumentRule, !rule.isDocumentRule else { return [] }
            return ["nooptext", "noop.txt"].contains(name) ? [.request] : Array(file.kinds.prefix(1))
        }
        return file.kinds.filter {
            switch $0 {
            case .script: rule.resourceTypes.contains(.script)
            case .image: rule.resourceTypes.contains(.image)
            case .media: rule.resourceTypes.contains(.media)
            case .request: rule.resourceTypes.contains(.fetch)
            }
        }
    }

    /// The addresses as a regular expression for JavaScript.
    private static func expression(for rule: NetworkRule) -> String? {
        let flags = rule.matchCase ? "" : "i"
        if rule.isRegex { return rule.pattern + flags }
        guard case .regexes(let expressions) = WebKitRegexTranslator.translate(pattern: rule.pattern, isRegex: false), expressions.count == 1
        else { return nil }
        return expressions[0] == ".*" ? "*" : "/\(expressions[0])/\(flags)"
    }
}
