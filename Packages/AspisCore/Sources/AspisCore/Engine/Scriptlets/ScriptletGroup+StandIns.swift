// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Something harmless in place of a file that was blocked. Not uBlock Origin's: `RedirectRule` makes them.
extension ScriptletGroup {
    static let standIns = ScriptletGroup(name: "stand-ins", scriptlets: [
        AuditedScriptlet("stand-in", positional: 3) { RedirectRule.Kind(rawValue: $0[0]) != nil && !$0[1].isEmpty }
    ])
}
