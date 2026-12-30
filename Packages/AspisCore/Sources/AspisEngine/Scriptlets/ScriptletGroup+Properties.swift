// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Properties of the page: set them, or stop the script that reads or writes them.
extension ScriptletGroup {
    static let properties = ScriptletGroup(name: "properties", scriptlets: [
        AuditedScriptlet("abort-on-property-read", "aopr", positional: 1),
        AuditedScriptlet("abort-on-property-write", "aopw", positional: 1),
        // Without a pattern for the calls it would only log.
        AuditedScriptlet("abort-on-stack-trace", "aost", positional: 2) { !$0[0].isEmpty && !$0[1].isEmpty },
        AuditedScriptlet("abort-current-script", "acs", "abort-current-inline-script", "acis", positional: 3),
        AuditedScriptlet("set-constant", "set", positional: 2, extraNames: ["as", "runAt"], loneOptions: moments) {
            isConstant($0[1]) && canSet($0)
        },
        AuditedScriptlet(
            "trusted-set-constant", "trusted-set", isTrustedOnly: true, positional: 2, extraNames: ["as", "runAt"], loneOptions: moments
        ) {
            isTrustedValue($0[1]) && canSet($0)
        }
    ])

    private static let moments: Set = ["loading", "1", "interactive", "end", "2", "complete", "idle", "3"]

    private static func canSet(_ arguments: AuditedScriptlet.Arguments) -> Bool {
        !arguments[0].isEmpty && moments.contains(arguments.extras["runAt"] ?? "1")
            && ["function", "callback", "resolved", "rejected"].contains(arguments.extras["as"] ?? "function")
    }

    static func isConstant(_ value: String) -> Bool { constantValues.contains(value) || value.isSmallInteger }

    /// What a trusted list may write: any text, or JSON after `json:` or in `{ "value": … }`.
    static func isTrustedValue(_ value: String) -> Bool {
        if isConstant(value) { return true }
        if value.hasPrefix("json:") { return String(value.dropFirst(5)).jsonValue != nil }
        if value.hasPrefix("{"), value.hasSuffix("}") { return (value.jsonValue as? [String: Any])?["value"] != nil }
        return true
    }

    /// Values `set-constant` can assign, as in uBlock Origin. Anything else needs `trusted-set-constant`.
    static let constantValues: Set<String> = [
        "undefined", "false", "true", "null", "", "''", "\"\"", "emptyStr", "emptyObj", "{}", "emptyArr", "[]",
        "noopFunc", "()=>{}", "trueFunc", "falseFunc", "throwFunc", "noopPromiseResolve", "noopPromiseReject",
        "yes", "no"
    ]
}
