// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Known scripts that look for ad blockers: stand-ins that find none.
extension ScriptletGroup {
    static let detectors = ScriptletGroup(name: "detectors", scriptlets: [
        AuditedScriptlet("bab-defuser", "nobab", positional: 0),
        AuditedScriptlet("fuckadblock-defuser", "nofab", positional: 0),
        AuditedScriptlet("popads-dummy", positional: 0),
        AuditedScriptlet("popads.net", "popads", positional: 0)
    ])
}
