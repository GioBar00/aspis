// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Requests of the page: answer them without the network, or change their answers.
extension ScriptletGroup {
    static let requests = ScriptletGroup(name: "requests", scriptlets: [
        AuditedScriptlet("no-xhr-if", "prevent-xhr", positional: 2) {
            hasText($0[0]) && ["", "true"].contains($0[1])
        },
        AuditedScriptlet("no-fetch-if", "prevent-fetch", positional: 3) {
            hasText($0[0]) && ["", "emptyObj", "emptyArr", "emptyStr", "true"].contains($0[1])
                && ["", "basic", "cors", "default", "error", "opaque"].contains($0[2])
        },
        AuditedScriptlet("trusted-replace-xhr-response", isTrustedOnly: true, positional: 3),
        AuditedScriptlet("trusted-replace-fetch-response", "trusted-rpfr", "trusted-replace-fetch", isTrustedOnly: true, positional: 3)
    ])

    private static func hasText(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }
}
