// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// JSON and other objects of the page: remove what is an ad from them.
extension ScriptletGroup {
    static let json = ScriptletGroup(name: "json", scriptlets: [
        AuditedScriptlet("json-prune", positional: 2),
        AuditedScriptlet("json-prune-fetch-response", positional: 2, extraNames: ["propsToMatch"]),
        AuditedScriptlet("json-prune-xhr-response", positional: 2, extraNames: ["propsToMatch"])
    ] + [false, true].flatMap { isTrusted in
        // The trusted forms may also write values. Without that, a query can only remove properties.
        let prefix = isTrusted ? "trusted-" : ""
        return ["json-edit-fetch-response", "json-edit-xhr-response"].map { name in
            AuditedScriptlet(prefix + name, isTrustedOnly: isTrusted, positional: 1, extraNames: ["propsToMatch"]) {
                JSONPathSyntax.accepts($0[0], trusted: isTrusted)
            }
        } + [
            AuditedScriptlet(prefix + "edit-inbound-object", isTrustedOnly: isTrusted, positional: 3) {
                $0[0].isPropertyPath && $0[1].isSmallInteger && JSONPathSyntax.accepts($0[2], trusted: isTrusted)
            }
        ]
    })
}
