// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Answering cookie banners. Not a scriptlet in the page: `banner-clicks.js` follows what `ClickRule` reads from the arguments.
extension ScriptletGroup {
    static let clicks = ScriptletGroup(name: "clicks", scriptlets: [
        AuditedScriptlet("trusted-click-element", isTrustedOnly: true, runsInPage: false, positional: 3) {
            ClickRule(arguments: $0.all) != nil
        }
    ])
}
