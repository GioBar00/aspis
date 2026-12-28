// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A network rule with `$redirect` or `$redirect-rule`: the page gets a harmless file in place of the blocked one, so it does not notice.
///
/// Safari's content blockers can only block, so the scriptlet `stand-in` does it in the page, after another rule has blocked the file. Aspis
/// does not block for `$redirect` itself: without Aspis: Extra the page would get nothing in its place, and could break.
///
/// Only for rules that name their sites, and only for files that are empty. Larger ones, such as `google-ima.js`, are programs of their own.
enum RedirectRule {
    /// What is replaced, as `stand-in` names it.
    enum Kind: String {
        case script, image, request
    }

    /// The rule as scriptlet rules, one for each kind of file. An exception switches off every stand-in on its sites. Empty for any other
    /// rule, and for what Aspis cannot do.
    static func scriptletRules(for rule: NetworkRule) -> [ScriptletRule] {
        guard !rule.advancedModifiers.isEmpty, !rule.isBadFilter, !rule.includeKeys.isEmpty, let resource = resource(of: rule) else { return [] }
        if rule.isException {
            return [ScriptletRule(raw: rule.raw, name: "stand-in", arguments: [], isException: true, domains: rule.domains)]
        }
        // The page's side does not know which sites belong together. A host in the pattern says enough.
        guard rule.advancedModifiers.count == 1, !rule.hasConflictingLoadType, rule.loadType == nil || rule.pattern.hasPrefix("||"),
              let pattern = expression(for: rule)
        else { return [] }
        return kinds(of: rule, resource: resource).map {
            ScriptletRule(raw: rule.raw, name: "stand-in", arguments: [$0.rawValue, pattern], isException: false, domains: rule.domains)
        }
    }

    /// The name of the file, without the priority after it (`noopjs:10`). Empty for an exception to all of them.
    private static func resource(of rule: NetworkRule) -> String? {
        for modifier in rule.advancedModifiers {
            let parts = modifier.split(separator: "=", maxSplits: 1)
            guard let name = parts.first?.lowercased(), name == "redirect" || name == "redirect-rule" else { continue }
            if parts.count == 2 { return parts[1].split(separator: ":").first.map(String.init) }
            return rule.isException ? "" : nil
        }
        return nil
    }

    private static func kinds(of rule: NetworkRule, resource: String) -> [Kind] {
        let isScript = ["noopjs", "noop.js", "empty"].contains(resource)
        let isImage = ["1x1.gif", "2x2.png", "3x2.png", "32x32.png"].contains(resource)
        guard isScript || isImage || ["nooptext", "noop.txt"].contains(resource) else { return [] }
        // Without a type, the file tells it.
        if rule.resourceTypes.isEmpty {
            guard rule.excludedResourceTypes.isEmpty, !rule.isSubdocumentRule, !rule.isDocumentRule else { return [] }
            return isScript ? [.script] : isImage ? [.image] : [.request]
        }
        var kinds: [Kind] = []
        if isScript, rule.resourceTypes.contains(.script) { kinds.append(.script) }
        if isImage, rule.resourceTypes.contains(.image) { kinds.append(.image) }
        if !isImage, rule.resourceTypes.contains(.fetch) { kinds.append(.request) }
        return kinds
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
