// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Properties of the page: set them, or stop the script that reads or writes them.
extension ScriptletGroup {
    static let properties = ScriptletGroup(name: "properties", scriptlets: [
        AuditedScriptlet("abort-on-property-read", "aopr", positional: 1),
        AuditedScriptlet("abort-on-property-write", "aopw", positional: 1),
        AuditedScriptlet("abort-current-script", "acs", "abort-current-inline-script", positional: 3),
        AuditedScriptlet("set-constant", "set", positional: 2, extraNames: ["as"]) {
            !$0[0].isEmpty && (constantValues.contains($0[1]) || $0[1].isSmallInteger)
                && ["function", "callback", "resolved", "rejected"].contains($0.extras["as"] ?? "function")
        }
    ])

    /// Values `set-constant` can assign, as in uBlock Origin. Anything else needs `trusted-set-constant`,
    /// which Aspis does not run.
    static let constantValues: Set<String> = [
        "undefined", "false", "true", "null", "", "''", "\"\"", "emptyStr", "emptyObj", "{}", "emptyArr", "[]",
        "noopFunc", "()=>{}", "trueFunc", "falseFunc", "throwFunc", "noopPromiseResolve", "noopPromiseReject",
        "yes", "no"
    ]
}
