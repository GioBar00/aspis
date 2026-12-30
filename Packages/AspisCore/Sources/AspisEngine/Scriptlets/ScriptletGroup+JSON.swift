// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// JSON and other objects of the page: remove what is an ad from them.
extension ScriptletGroup {
    static let json = ScriptletGroup(name: "json", scriptlets: [
        AuditedScriptlet("json-prune", positional: 2),
        AuditedScriptlet("json-prune-fetch-response", positional: 2, extraNames: ["propsToMatch"]),
        AuditedScriptlet("json-prune-xhr-response", positional: 2, extraNames: ["propsToMatch"])
    ] + edits(isTrusted: false) + edits(isTrusted: true))

    /// The `edit` scriptlets. The trusted forms may also write values. Without that, a query can only remove properties.
    private static func edits(isTrusted: Bool) -> [AuditedScriptlet] {
        func edit(
            _ name: String, positional: Int, extraNames: Set<String> = [], accepts: @escaping @Sendable (AuditedScriptlet.Arguments) -> Bool
        ) -> AuditedScriptlet {
            AuditedScriptlet(
                (isTrusted ? "trusted-" : "") + name, isTrustedOnly: isTrusted, positional: positional, extraNames: extraNames, accepts: accepts
            )
        }
        let answersAndRequests = [
            "json-edit-xhr-response", "json-edit-xhr-request", "json-edit-fetch-response", "json-edit-fetch-request",
            "jsonl-edit-xhr-response", "jsonl-edit-fetch-response"
        ].map { name in
            edit(name, positional: 1, extraNames: ["propsToMatch"]) { JSONPathSyntax.accepts($0[0], trusted: isTrusted) }
        }
        let objects = ["edit-outbound-object", "edit-this-object", "edit-object-on-setter"].map { name in
            edit(name, positional: 2) { $0[0].isPropertyPath && JSONPathSyntax.accepts($0[1], trusted: isTrusted) }
        }
        return answersAndRequests + objects + [
            edit("json-edit", positional: 1, extraNames: ["matches"]) { JSONPathSyntax.accepts($0[0], trusted: isTrusted) },
            edit("edit-inbound-object", positional: 3) {
                $0[0].isPropertyPath && $0[1].isSmallInteger && JSONPathSyntax.accepts($0[2], trusted: isTrusted)
            }
        ]
    }
}
