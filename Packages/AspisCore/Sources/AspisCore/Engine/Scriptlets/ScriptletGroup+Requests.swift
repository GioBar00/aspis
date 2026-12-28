// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Requests of the page: answer them without the network, or change their answers.
extension ScriptletGroup {
    static let requests = ScriptletGroup(name: "requests", scriptlets: [
        AuditedScriptlet("no-xhr-if", "prevent-xhr", positional: 2) {
            hasText($0[0]) && isStandIn($0[1])
        },
        AuditedScriptlet("no-fetch-if", "prevent-fetch", positional: 3) {
            hasText($0[0]) && isStandIn($0[1]) && isResponseOption($0[2], names: ["ok", "type", "statusText"])
        },
        AuditedScriptlet("trusted-prevent-xhr", isTrustedOnly: true, positional: 2) {
            hasText($0[0]) && isTrustedStandIn($0[1])
        },
        AuditedScriptlet("trusted-prevent-fetch", isTrustedOnly: true, positional: 3) {
            hasText($0[0]) && isTrustedStandIn($0[1]) && isResponseOption($0[2], names: ["ok", "type", "statusText", "headers"])
        },
        AuditedScriptlet("trusted-replace-xhr-response", isTrustedOnly: true, positional: 3),
        AuditedScriptlet("trusted-replace-fetch-response", "trusted-rpfr", "trusted-replace-fetch", isTrustedOnly: true, positional: 3)
    ])

    private static func hasText(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The answers uBlock Origin has words for. `war:`, a file of its own, is not among Aspis's.
    private static func isStandIn(_ word: String) -> Bool {
        ["", "emptyObj", "emptyArr", "emptyStr", "true"].contains(word)
            || word.range(of: #"^length:\d+(-\d+)?$"#, options: .regularExpression) != nil
    }

    private static func isTrustedStandIn(_ text: String) -> Bool {
        isStandIn(text) || !(text.hasPrefix("length:") || text.hasPrefix("war:"))
    }

    private static func isResponseOption(_ option: String, names: Set<String>) -> Bool {
        if ["", "basic", "cors", "default", "error", "opaque"].contains(option) { return true }
        guard let options = option.jsonValue as? [String: Any] else { return false }
        return names.isSuperset(of: options.keys)
    }
}
