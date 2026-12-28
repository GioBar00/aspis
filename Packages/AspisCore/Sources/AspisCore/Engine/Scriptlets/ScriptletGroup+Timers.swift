// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Timers of the page: hold them back or make them run faster.
extension ScriptletGroup {
    static let timers = ScriptletGroup(name: "timers", scriptlets: [
        AuditedScriptlet("no-setTimeout-if", "nostif", "settimeout-defuser", positional: 2),
        AuditedScriptlet("no-setInterval-if", "nosiif", "setinterval-defuser", positional: 2),
        AuditedScriptlet("nano-setTimeout-booster", "nano-stb", positional: 3),
        AuditedScriptlet("nano-setInterval-booster", "nano-sib", positional: 3)
    ])
}
