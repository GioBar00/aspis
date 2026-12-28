// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Windows and tabs: ones the page opens, and pages that load themselves anew.
extension ScriptletGroup {
    static let windows = ScriptletGroup(name: "windows", scriptlets: [
        AuditedScriptlet("no-window-open-if", "nowoif", "prevent-window-open", "window.open-defuser", positional: 3) {
            ($0[1].isEmpty || $0[1].isWholeNumber) && ["", "obj", "blank"].contains($0[2])
        },
        AuditedScriptlet("disable-newtab-links", positional: 0),
        AuditedScriptlet("window-close-if", "close-window", positional: 1),
        AuditedScriptlet("refresh-defuser", "prevent-refresh", positional: 1) { $0[0].isEmpty || Double($0[0]) != nil }
    ])
}
