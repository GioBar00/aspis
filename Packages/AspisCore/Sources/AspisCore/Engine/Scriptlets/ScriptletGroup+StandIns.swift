// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Something harmless in place of a file that was blocked. `stand-in` is not uBlock Origin's: `RedirectRule` makes it. The others are
/// programs that a list can also ask for by name, for a page that needs them before it asks for the file.
extension ScriptletGroup {
    static let standIns = ScriptletGroup(name: "stand-ins", scriptlets: [
        AuditedScriptlet("stand-in", positional: 3) { RedirectRule.Kind(rawValue: $0[0]) != nil && !$0[1].isEmpty },
        AuditedScriptlet("google-ima", positional: 0),
        AuditedScriptlet("fingerprint2", positional: 0),
    ])
}
