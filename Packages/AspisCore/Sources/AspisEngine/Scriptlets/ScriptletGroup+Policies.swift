// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// What a page may not do. Not uBlock Origin's: `ContentPolicyRule` makes them.
extension ScriptletGroup {
    static let policies = ScriptletGroup(name: "policies", scriptlets: [
        AuditedScriptlet("forbid", positional: 1) { ContentPolicyRule.Ability(rawValue: $0[0]) != nil }
    ])
}
